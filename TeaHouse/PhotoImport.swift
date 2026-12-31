import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension DraftFile {
  // Resize large photos, apply orientation, and leave location metadata out of the exported JPEG.
  static func photo(_ item: PhotosPickerItem) async throws -> DraftFile {
    guard let bytes = try await item.loadTransferable(type: Data.self),
      let source = CGImageSourceCreateWithData(bytes as CFData, nil)
    else { throw TeaError("无法读取照片") }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3072,
    ]
    let encoded = NSMutableData()
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let output = CGImageDestinationCreateWithData(
        encoded, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw TeaError("无法转换照片") }
    CGImageDestinationAddImage(
      output, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
    guard CGImageDestinationFinalize(output), encoded.length <= 10 * 1_048_576 else {
      throw TeaError("照片过大，请选择其他照片")
    }
    return DraftFile(
      filename: "照片-" + String(UUID().uuidString.prefix(6)) + ".jpg", data: encoded as Data)
  }
}
struct PhotoImport: ViewModifier {
  @Binding var show: Bool
  @Binding var busy: Bool
  @Binding var error: String
  @State private var item: PhotosPickerItem?
  let accept: @MainActor (DraftFile) async throws -> Void
  func body(content: Content) -> some View {
    content.photosPicker(isPresented: $show, selection: $item, matching: .images)
      .onChange(of: item) { _, chosen in
        guard let chosen else { return }
        item = nil
        busy = true
        error = ""
        Task {
          defer { busy = false }
          do { try await accept(DraftFile.photo(chosen)) } catch {
            self.error = error.localizedDescription
          }
        }
      }
  }
}
