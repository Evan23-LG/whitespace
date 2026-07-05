import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Generate a QR code image from a string (URL, app link, or any text). Uses the
/// built-in CoreImage generator — no dependencies.
enum QRCode {
    /// Render a crisp QR PNG for `string`, embed the payload as PNG metadata,
    /// save it under the workspace's images folder, and return the file path.
    static func generatePNG(for string: String) -> String? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")   // 15% error correction
        guard let output = filter.outputImage else { return nil }

        // The generator emits ~25px modules; scale up nearest-neighbor for sharp edges.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }

        let path = Workspace.imagesDir.appendingPathComponent("qr-\(UUID().uuidString).png")
        // Write via ImageIO so the payload can be attached as PNG metadata: it
        // goes into both the standard Description and a private Whitespace key.
        guard let dest = CGImageDestinationCreateWithURL(
            path as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let props: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: string],
        ]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? path.path : nil
    }

    /// Recover the payload the app embedded when generating a QR PNG, if any.
    static func payload(fromPNGAt path: String) -> String? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] else { return nil }
        return png[kCGImagePropertyPNGDescription] as? String
    }
}
