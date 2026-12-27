// Apple-only, and excluded from the Linux build via `Package.swift`'s `applePlatformOnly` list, like
// `TextKitBlockMeasurer.swift`.
#if canImport(UIKit)

    import UIKit

    /// The microphone a bubble draws where a dictation marker stood (``DictationMarkers``), as an image
    /// both the measurer and the view read, so the room a line reserves for it is the room it takes.
    ///
    /// It stands on the baseline and is no taller than the letters beside it, so no line grows for it.
    /// The words follow without a space of their own, and the gap to them is part of the image.
    public enum DictationMicrophone {

        /// A template image, which takes the colour of the text around it.
        public static func image(for environment: MeasurementEnvironment) -> UIImage {
            let category = UIContentSizeCategory(rawValue: environment.sizeCategoryToken)
            let font = UIFont.systemFont(ofSize: PaiTypography.markdownBody.pointSize(for: category))
            let key = "\(font.pointSize)" as NSString
            if let image = cache.object(forKey: key) { return image }

            let height = font.ascender.rounded(.down)
            let symbol =
                UIImage(systemName: Sign.dictate.symbol, withConfiguration: UIImage.SymbolConfiguration(font: font))
                ?? UIImage()
            let scale = min(1, height / max(symbol.size.height, 1))
            let drawn = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            let size = CGSize(width: (drawn.width + font.pointSize * 0.28).rounded(.up), height: height)
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                symbol.draw(in: CGRect(origin: CGPoint(x: 0, y: (height - drawn.height) / 2), size: drawn))
            }.withRenderingMode(.alwaysTemplate)
            cache.setObject(image, forKey: key)
            return image
        }

        /// Safe from any thread, as `NSCache` is documented to be.
        private nonisolated(unsafe) static let cache = NSCache<NSString, UIImage>()
    }

#endif
