import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Food photos stay in memory. Only the chosen item is requested from Photos.
@MainActor struct FoodCaptureView: View {
    let onCapture: (Data) -> Void
    let onCancel: () -> Void

    private enum CameraState { case checking, ready, denied, unavailable }
    @State private var state = CameraState.checking
    @State private var shutter = FoodCameraShutter()
    @State private var selection: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var finished = false
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if state == .ready {
                FoodCameraPreview(shutter: shutter, receive: receive, cancel: cancel)
                    .ignoresSafeArea()
            }
            VStack(spacing: 16) {
                HStack {
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .accessibilityLabel("Luk")
                    Spacer()
                    photoPicker
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                        .opacity(state == .ready ? 1 : 0)
                        .disabled(state != .ready)
                }
                Spacer()
                switch state {
                case .checking:
                    ProgressView()
                case .ready:
                    Text("Stregkode, næringsdeklaration eller måltid")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                    Button {
                        guard let camera = shutter.camera, !takingPhoto else { return }
                        takingPhoto = true
                        camera.takePicture()
                    } label: {
                        Circle().fill(.white).padding(5)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .frame(width: 72, height: 72)
                    }
                    .disabled(takingPhoto || selection != nil)
                    .accessibilityLabel("Tag billede")
                case .denied, .unavailable:
                    Image(systemName: "camera").font(.largeTitle)
                    Text(state == .denied ? "Kameraadgang er slået fra" : "Kameraet er ikke tilgængeligt")
                        .font(.headline)
                    photoPicker.buttonStyle(.borderedProminent).controlSize(.large)
                    Spacer()
                }
            }
            .padding()
            if takingPhoto || selection != nil {
                ProgressView().padding().background(.black.opacity(0.7), in: Circle())
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .task {
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                state = .unavailable
                return
            }
            var allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                allowed = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled, !finished else { return }
            state = allowed ? .ready : .denied
        }
        .task(id: selection) {
            guard let selection else { return }
            let data = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            receive(data)
        }
        .alert("Billedet kunne ikke læses. Prøv igen.", isPresented: $failed) {
            Button("OK") {}
        }
    }

    private var photoPicker: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label("Vælg foto", systemImage: "photo")
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(takingPhoto || selection != nil)
    }

    private func cancel() {
        guard !finished else { return }
        finished = true
        onCancel()
    }

    private func receive(_ data: Data?) {
        guard !finished else { return }
        guard let data, !data.isEmpty else {
            takingPhoto = false
            selection = nil
            failed = true
            return
        }
        finished = true
        onCapture(data)
    }
}

@MainActor private final class FoodCameraShutter {
    weak var camera: UIImagePickerController?
}

private struct FoodCameraPreview: UIViewControllerRepresentable {
    let shutter: FoodCameraShutter
    let receive: (Data?) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.cameraCaptureMode = .photo
        camera.showsCameraControls = false
        camera.delegate = context.coordinator
        shutter.camera = camera
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let preview: FoodCameraPreview
        init(_ preview: FoodCameraPreview) { self.preview = preview }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { preview.cancel() }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { preview.receive(nil); return }
            Task { [weak self] in
                let data = await Task.detached(priority: .userInitiated) {
                    image.jpegData(compressionQuality: 0.9)
                }.value
                self?.preview.receive(data)
            }
        }
    }
}
