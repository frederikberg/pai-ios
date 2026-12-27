#if DEBUG

    import PAIKit
    import SwiftUI
    import UIKit

    /// How tall one line of a bubble is drawn with the microphone put in it in different ways.
    @MainActor
    enum SignVariants {
        static func heights(environment: MeasurementEnvironment) -> [String: Double] {
            let font: Font = PaiTypography.body.font
            let image: UIImage = DictationMicrophone.image(for: environment)
            let sign: Text = Text("\(Image(uiImage: image).renderingMode(.template))")
            let words: Text = Text("words").font(font)
            let half: UIImage = UIGraphicsImageRenderer(
                size: CGSize(width: image.size.width, height: (image.size.height * 0.7).rounded(.down))
            ).image { _ in }
            let small: Text = Text("\(Image(uiImage: half))").font(font)
            let native: Text = Text("\(Image(systemName: Sign.dictate.symbol))").font(font)
            let variants: [String: Text] = [
                "words": words,
                "noFont": Text("\(sign)\(words)"),
                "font": Text("\(sign.font(font))\(words)"),
                "fontOutside": Text("\(sign.font(font))\(words)").font(font),
                "lowered": Text("\(sign.font(font).baselineOffset(-2))\(words)").font(font),
                "smaller": Text("\(small)\(words)").font(font),
                "native": Text("\(native)\(words)").font(font),
                "signAlone": sign.font(font),
            ]
            var heights: [String: Double] = ["image": Double(image.size.height)]
            for (name, text) in variants {
                let size = UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: 400, height: 400))
                heights[name] = Double(size.height)
            }
            return heights
        }
    }

#endif
