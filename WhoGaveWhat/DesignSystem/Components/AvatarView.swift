import SwiftUI
import UIKit

/// Avatar sizes shared by every screen; avatars are always circles.
enum AvatarSize {
    case mini
    case small
    case compact
    case regular
    case medium
    case large
    case hero

    var points: CGFloat {
        switch self {
        case .mini: 20
        case .small: 28
        case .compact: 36
        case .regular: 44
        case .medium: 56
        case .large: 84
        case .hero: 112
        }
    }
}

struct AvatarView: View {
    let initials: String
    let color: Color
    var size: AvatarSize = .regular
    var imageData: Data?

    var body: some View {
        Group {
            if let image = imageData.flatMap(AvatarImageCache.image) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if initials.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size.points * 0.42, weight: .medium))
                    .foregroundColor(Color.onFill.opacity(0.9))
            } else {
                Text(initials)
                    .font(.system(size: size.points * 0.4, weight: .semibold, design: .rounded))
                    .foregroundColor(Color.onFill)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
        }
        .frame(width: size.points, height: size.points)
        .background(color)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.separatorLine, lineWidth: 0.5))
    }
}

extension AvatarView {
    init(person: Person, size: AvatarSize) {
        self.init(initials: person.name.initials, color: person.color, size: size, imageData: person.imageData)
    }
}

/// Photos shrunk to the largest avatar, so a list with the same faces in every row decodes each once.
@MainActor
private enum AvatarImageCache {
    private static let images = NSCache<NSData, UIImage>()

    static func image(for data: Data) -> UIImage? {
        if let cached = images.object(forKey: data as NSData) { return cached }
        let side = AvatarSize.hero.points * 3
        guard let image = UIImage(data: data) else { return nil }
        let scale = side / max(min(image.size.width, image.size.height), 1)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let thumbnail = scale < 1 ? image.preparingThumbnail(of: size) ?? image : image
        images.setObject(thumbnail, forKey: data as NSData)
        return thumbnail
    }
}
