import CoreImage.CIFilterBuiltins
import UIKit
import UniformTypeIdentifiers

/// Copying to the pasteboard (01 › *Secrets*): secrets for this device only, not Handoff, for 2 minutes.
enum Pasteboard {
    static let secretLifetime: TimeInterval = 120

    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }

    static func copySecret(_ text: String, now: Date = .now) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: now.addingTimeInterval(secretLifetime)])
    }
}

/// QR codes (02 › Stack: CoreImage).
enum QRCode {
    /// A sharp image of the code, `scale` pixels per module.
    static func image(for text: String, scale: CGFloat = 12) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
            let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: image)
    }
}
