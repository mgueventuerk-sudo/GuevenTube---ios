import SwiftUI
import CoreImage.CIFilterBuiltins

/// QR-Code aus Text (CoreImage, ohne Zusatzpaket). Weiß auf Schwarz wäre für Scanner unsicher: immer Schwarz auf Weiß mit Rand.
struct TVQRCode: View {
    let text: String
    var size: CGFloat = 320

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none).resizable().scaledToFit()
                .frame(width: size, height: size)
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel("QR-Code zum Anmelden")
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
