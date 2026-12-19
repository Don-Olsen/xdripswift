"""Independent, opt-in source snapshots in the owner's private iCloud Drive.

Only committed, explicitly selected Git refs enter a bundle. No release
artifacts, working directories, local Git configuration or stash are copied.
"""
import argparse
import ctypes
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile

from build_lock import build_lock, pass_fds
import release_archive as archive
from release_archive import require, safe_path
import release_cleanup as guard


def check_private(folder):
    # Foundation metadata only. Never copy source into a shared iCloud folder.
    script = """
    ObjC.import('Foundation')
    function run(argv) {
        const url = $.NSURL.fileURLWithPath(argv[0])
        const keys = [$.NSURLIsUbiquitousItemKey, $.NSURLUbiquitousItemIsSharedKey,
                      $.NSURLIsDirectoryKey]
        const data = url.resourceValuesForKeysError($(keys), null)
        return JSON.stringify(keys.map(k => ObjC.unwrap(data.objectForKey(k))))
    }
    """
    result = subprocess.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", script, str(folder)],
                            text=True, capture_output=True, timeout=30, pass_fds=pass_fds())
    require(result.returncode == 0 and json.loads(result.stdout) == [True, False, True],
            "Cannot confirm a private iCloud Drive folder")


def git(repo, *args):
    # A restoration must not accidentally borrow objects or refs from the live checkout.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_OPTIONAL_LOCKS="0", GIT_NO_REPLACE_OBJECTS="1", GIT_TERMINAL_PROMPT="0")
    result = subprocess.run(["git", "-c", "core.hooksPath=/dev/null", *args],
                            cwd=repo, env=env, text=True, capture_output=True, pass_fds=pass_fds())
    require(result.returncode == 0, "Source backup Git check failed: " + args[0])
    return result.stdout.strip()


def release_refs(root, state, extra_branches):
    name = state["tag"]
    require(state.get("step") == "status-recorded" and state.get("appleStatus") == "internal-testing"
            and archive.NAME.fullmatch(name) and name == f"testflight-{state['version']}-{state['build']}",
            "Expected a completed internal release")
    tag = "refs/tags/" + name
    branch = "refs/heads/" + state["branch"]
    git(root, "check-ref-format", branch)
    require(git(root, "cat-file", "-t", tag) == "tag"
            and git(root, "rev-parse", tag + "^{}") == state["checkpoint"]
            and git(root, "rev-parse", tag + "^{tree}") == state["tree"],
            "Release checkpoint or tag mismatch")
    git(root, "merge-base", "--is-ancestor", state["checkpoint"], state["statusCommit"])
    refs = {tag: git(root, "rev-parse", tag), branch: state["statusCommit"]}
    for local in extra_branches:
        require(local.startswith("local/"), "Only named local work branches can be added")
        ref = "refs/heads/" + local
        git(root, "check-ref-format", ref)
        refs[ref] = git(root, "rev-parse", ref)
    return refs


def check_bundle(package, refs, scratch):
    # Verify a full standalone history and exercise real recovery, including every local branch.
    with tempfile.TemporaryDirectory(dir=scratch) as empty:
        git(empty, "init", "-q", "--bare")
        git(empty, "bundle", "verify", str(package))
        git(empty, "fetch", "--quiet", "--no-tags", str(package), *(ref + ":" + ref for ref in refs))
        restored = {line.split()[1]: line.split()[0] for line in git(empty, "show-ref").splitlines()}
        require(restored == refs, "Restored source refs differ")
        git(empty, "fsck", "--strict", "--no-reflogs", "--no-progress")


def cloud_ready(s):
    return s.get("isUploaded") is True and s.get("isUploading") is False


def publish(source, target):
    """Atomic no-clobber publication from the local catalog on the same volume."""
    safe_path(source)
    safe_path(target)
    check_private(target.parent)
    if sys.platform == "darwin":
        rename = ctypes.CDLL(None, use_errno=True).renamex_np
        rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
        rename.restype = ctypes.c_int
        # macOS <sys/stdio.h> RENAME_EXCL. Never replace an unrelated cloud file.
        if rename(os.fsencode(source), os.fsencode(target), 0x00000004):
            number = ctypes.get_errno()
            raise OSError(number, os.strerror(number))
    else:  # Offline fixtures on other POSIX hosts.
        os.link(source, target)
        source.unlink()


def recovery_note(package, receipt, record, cloud, timeout, branch):
    note = safe_path(package.parent / "Gendan.txt")
    if receipt.get("guideUploadedAt") and note.is_file():
        return
    names = "\n".join(f"{key}  {value}" for key, value in sorted(receipt["refs"].items()))
    text = (f"xDrip · {receipt['tag']}\n\n"
            "Hent .gitbundle-filen i Finder. Åbn Terminal i samme mappe.\n"
            "Sammenlign kontrolsummen med den nedenfor før gendannelse.\n"
            "Brug en ny mappe uden for iCloud til den gendannede kode.\n\n"
            f"shasum -a 256 {package.name}\n{receipt['sha256']}\n\n"
            f"git clone -b {shlex.quote(branch)} ./{package.name} ~/Developer/{receipt['tag']}-gendannet\n"
            f"git -C ~/Developer/{receipt['tag']}-gendannet branch -a\n\n"
            "Efter gendannelse peger origin på den lokale kopi. Kontrollér Git-fjernlager og "
            "signering før næste udgivelse. Nøgler, byggemapper og lokale indstillinger "
            "følger ikke med.\n\n" + names + "\n")
    if not os.path.lexists(note):
        with tempfile.TemporaryDirectory(dir=record.parent) as temp:
            path = Path(temp) / note.name
            with path.open("x", encoding="utf-8") as stream:
                stream.write(text)
                stream.flush()
                os.fsync(stream.fileno())
            publish(path, note)
    require(note.is_file() and note.stat().st_nlink == 1 and note.read_text() == text,
            "Unexpected recovery guide in source archive")
    archive.wait_cloud(cloud, note, cloud_ready, timeout)
    receipt["guideUploadedAt"] = archive.stamp()
    archive.save_json(record, receipt)


def verify_cloud(package, receipt, record, cloud, timeout):
    def wait(test):
        archive.wait_cloud(cloud, package, test, timeout)

    def verify_bytes():
        safe_path(package)
        require(package.is_file() and package.stat().st_nlink == 1
                and archive.digest(package) == receipt["sha256"], "Source snapshot checksum mismatch")

    def release_download():
        guard.idle()
        guard.ensure_unopened([str(package.parent)])
        verify_bytes()
        cloud.evict(package)
        wait(lambda s: s.get("dataless") is True)

    wait(cloud_ready)
    if not cloud.status(package).get("dataless"):
        release_download()
    wait(lambda s: s.get("dataless") is True)
    cloud.download(package)
    wait(lambda s: cloud_ready(s) and s.get("downloaded") is True and s.get("dataless") is False)
    verify_bytes()
    check_bundle(package, receipt["refs"], record.parent)
    receipt["verifiedAt"] = archive.stamp()
    archive.save_json(record, receipt)
    release_download()
    receipt["cloudEvictedAt"] = archive.stamp()
    archive.save_json(record, receipt)
    print("Source backup restored, checked and evicted locally:", package.name, flush=True)
    return receipt


def automatic_backup(root, state, *, extra_branches=(), cloud=None):
    root = Path(root).resolve()
    catalog = safe_path(root / "build/release-automation/source-backup")
    opt_in = safe_path(catalog / "config.json")
    if not opt_in.exists() or archive.read_json(opt_in).get("enabled") is not True:
        return None
    config = archive.load_config(root)
    if not config:
        return None
    with build_lock():
        refs = release_refs(root, state, extra_branches)
        name = state["tag"]
        record = safe_path(catalog / (name + ".json"))
        base = safe_path(Path(config["icloudRoot"]))
        folder = safe_path(base / "Kildekode" / name)
        package = safe_path(folder / (name + ".gitbundle"))
        check_private(base)
        for directory in (folder.parent, folder):
            directory.mkdir(mode=0o700, exist_ok=True)
            check_private(directory)
        receipt = None
        if record.exists():
            receipt = archive.read_json(record)
            require(receipt["tag"] == name and receipt["checkpoint"] == state["checkpoint"]
                    and receipt["refs"]["refs/tags/" + name] == refs["refs/tags/" + name]
                    and all(receipt["refs"].get("refs/heads/" + b) == refs["refs/heads/" + b]
                            for b in extra_branches),
                    "A different source backup owns this release name")
        if os.path.lexists(package):
            require(receipt is not None and package.is_file() and package.stat().st_nlink == 1
                    and package.stat().st_size == receipt["bytes"], "Unrecognized or changed source snapshot")
        else:
            # An interrupted publication may have saved the intent without a cloud file.
            require(not receipt or (not receipt.get("verifiedAt") and receipt["refs"] == refs),
                    "Previously verified backup missing or pending refs changed")
            guard.idle()
            require(all(git(root, "rev-parse", ref) == oid for ref, oid in refs.items()),
                    "Branch no longer points at the recorded release status")
            with tempfile.TemporaryDirectory(dir=catalog) as work:
                source = Path(work) / "snapshot.gitbundle"
                git(root, "bundle", "create", str(source), *refs)
                actual = {line.split()[1]: line.split()[0]
                          for line in git(root, "bundle", "list-heads", str(source)).splitlines()}
                require(actual == refs, "Git refs changed while creating the source snapshot")
                require(shutil.disk_usage(catalog).free > 2 * source.stat().st_size,
                        "Insufficient local space to verify the source backup")
                receipt = {"tag": name, "checkpoint": state["checkpoint"], "refs": refs,
                           "bytes": source.stat().st_size, "sha256": archive.digest(source),
                           "createdAt": archive.stamp()}
                source.chmod(0o600)
                with source.open("rb") as stream:
                    os.fsync(stream.fileno())
                archive.save_json(record, receipt)
                publish(source, package)
        cloud = cloud or archive.CloudBackend(root)
        timeout = config["waitSeconds"]
        if receipt.get("verifiedAt") and receipt.get("cloudEvictedAt"):
            # Never rehydrate a verified snapshot for a repeated status update.
            status = archive.wait_cloud(cloud, package, cloud_ready, timeout)
            require(status.get("dataless") is True or archive.digest(package) == receipt["sha256"],
                    "Source snapshot checksum mismatch")
        else:
            print("Checking iCloud source snapshot:", name, flush=True)
            verify_cloud(package, receipt, record, cloud, timeout)
        recovery_note(package, receipt, record, cloud, timeout, state["branch"])
        return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Create or verify the source snapshot")
    parser.add_argument("--include-branch", action="append", default=[], help="Also include a named local/ branch")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[1]
    with build_lock():
        _, current = archive.current_release(repo)
        if args.apply:
            result = automatic_backup(repo, current, extra_branches=args.include_branch)
            print("Verified at " + result["verifiedAt"] if result else "Source backup disabled")
        else:
            print(json.dumps(release_refs(repo, current, args.include_branch), indent=2))
