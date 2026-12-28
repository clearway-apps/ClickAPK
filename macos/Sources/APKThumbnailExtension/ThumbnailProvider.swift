import Foundation
import CoreGraphics
import CoreText
import QuickLookThumbnailing
#if canImport(ClickAPKCore)
import ClickAPKCore
#endif

@objc(APKThumbnailProvider)
public final class APKThumbnailProvider: QLThumbnailProvider {
    public override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let maximum = request.maximumSize
        let longest = max(maximum.width, maximum.height)
        let pixelSize = max(64, min(1024, Int(ceil(longest * request.scale))))
        let payload = APKParser.parseForThumbnail(url: request.fileURL, iconPixelSize: pixelSize)
        let format = payload.kind.badgeLabel

        guard let icon = payload.iconImage else {
            let file = Bundle(for: APKThumbnailProvider.self).url(forResource: format, withExtension: "png")
            handler(file.map { QLThumbnailReply(imageFileURL: $0) }, nil)
            return
        }

        // Finder supplies the rounded frame and shadow. Fill it to the edges, using
        // the artwork's aspect ratio so a rectangular icon needs no letterboxing.
        let width = CGFloat(icon.width), height = CGFloat(icon.height)
        let scale = min(maximum.width / width, maximum.height / height)
        let size = CGSize(width: max(request.minimumSize.width, width * scale),
                          height: max(request.minimumSize.height, height * scale))
        // Only crop when Quick Look's minimum dimensions prevent an exact aspect fit.
        let fill = max(size.width / width, size.height / height)
        let rect = CGRect(x: (size.width - width * fill) / 2, y: (size.height - height * fill) / 2,
                          width: width * fill, height: height * fill)
        let reply = QLThumbnailReply(contextSize: size) { (ctx: CGContext) -> Bool in
            // Some Quick Look contexts are already scaled to points, others use device pixels.
            if ctx.width > 0 && ctx.height > 0 && abs(ctx.ctm.a - 1) < 0.01 && size.width > 0 && size.height > 0 {
                ctx.scaleBy(x: CGFloat(ctx.width) / size.width, y: CGFloat(ctx.height) / size.height)
            }
            ctx.interpolationQuality = .high
            ctx.draw(icon, in: rect)
            if min(size.width, size.height) >= 64 {
                Self.drawFormatBadge(format, in: ctx, size: size)
            }
            return true
        }
        handler(reply, nil)
    }

    private static func drawFormatBadge(_ format: String, in ctx: CGContext, size: CGSize) {
        let side = min(size.width, size.height)
        let fontSize = max(8, side * 0.104)
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)
        ]
        guard let label = CFAttributedStringCreate(nil, format as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(label)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let width = bounds.width + fontSize
        let height = bounds.height + 0.65 * fontSize
        let rect = CGRect(x: size.width - side * 0.03 - width, y: side * 0.03, width: width, height: height)
        let radius = height * 0.38
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.006), blur: side * 0.016,
                      color: CGColor(gray: 0, alpha: 0.22))
        ctx.setFillColor(CGColor(red: 0.11, green: 0.16, blue: 0.22, alpha: 0.95))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.94))
        ctx.setLineWidth(max(1, side * 0.01))
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: rect.midX - bounds.midX, y: rect.midY - bounds.midY)
        CTLineDraw(line, ctx)
    }
}
