// The pieces of Rick the app and the widgets both draw: his sprite, read from
// the frames folder bundled with each, scaled by whole points so the pixel
// art stays crisp; his lines; the paper-and-ink colours of the Mac bubble.

import SwiftUI
import UIKit
import WidgetKit

enum RickArt {
    static let paper = Color(red: 0.965, green: 0.953, blue: 0.925)
    static let ink = Color(red: 0.090, green: 0.071, blue: 0.059)
    static let night = Color(red: 0.114, green: 0.106, blue: 0.098)
    static let orange = Color(red: 0.851, green: 0.467, blue: 0.341)

    static let manifest: Manifest? = {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "frames"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }()

    /// His lines, the quotes that ship with him, and your own (my-quotes.txt,
    /// kept out of git), all in one deck.
    static let deck: Deck = {
        func read(_ name: String) -> String {
            let url = Bundle.main.url(forResource: name, withExtension: "txt")
            return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
        return Deck(Lines.parse(read("lines")) + Quotes.parse(read("quotes")) + Quotes.parse(read("my-quotes")))
    }()

    /// Those of his lines you can go and do (actions.txt).
    static let actions: Set<String> = {
        let url = Bundle.main.url(forResource: "actions", withExtension: "txt")
        return Actions.parse(url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    }()

    /// The thought with these words — a quote comes back with who said it.
    static func thought(for text: String) -> Thought {
        deck.all.first { $0.text == text } ?? Thought(text: text, theme: "")
    }

    private static var cache: [String: UIImage] = [:]

    static func image(_ file: String) -> UIImage? {
        if let hit = cache[file] { return hit }
        let name = (file as NSString).deletingPathExtension
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "frames"),
            let image = UIImage(contentsOfFile: url.path)
        else { return nil }
        cache[file] = image
        return image
    }

    static func image(for pose: Pose, outfit: String?) -> UIImage? {
        manifest?.file(for: pose, outfit: outfit).flatMap(image)
    }
}

/// Rick at the biggest whole number of points per sprite pixel that fits.
/// Fractional scaling makes some pixels a device pixel wider than their
/// neighbours, which reads as a wobble along every straight edge.
struct RickSprite: View {
    let image: UIImage?
    var maxPoints: CGFloat = 8

    var body: some View {
        GeometryReader { space in
            let width = CGFloat(RickArt.manifest?.width ?? 26)
            let height = CGFloat(RickArt.manifest?.height ?? 38)
            let points = max(1, min(maxPoints, floor(min(space.size.width / width, space.size.height / height))))
            if let image {
                fullColor(Image(uiImage: image).interpolation(.none).resizable())
                    .frame(width: width * points, height: height * points)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .accessibilityLabel("Rick")
            }
        }
    }

    /// On a Clear or Tinted home screen iOS recolours a widget's images to
    /// the theme, and pixel art comes out as a white blob. He keeps his colours.
    @ViewBuilder private func fullColor(_ image: Image) -> some View {
        if #available(iOS 18.0, *) {
            image.widgetAccentedRenderingMode(.fullColor)
        } else {
            image
        }
    }
}

/// His line, the way the Mac bubble sets it: Georgia, ink on paper.
struct ThoughtText: View {
    let text: String
    var size: CGFloat = 17

    var body: some View {
        Text(text)
            .font(.custom("Georgia", size: size, relativeTo: .body))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .minimumScaleFactor(0.7)
    }
}

extension Thought {
    /// Opening the app on this exact line: rick://thought?text=…
    var link: URL {
        var parts = URLComponents()
        parts.scheme = "rick"
        parts.host = "thought"
        parts.queryItems = [URLQueryItem(name: "text", value: text)]
        return parts.url ?? URL(string: "rick://thought")!
    }
}
