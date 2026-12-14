import AppInfrastructure
import LibraryCore
import SwiftUI
import UIKit

/// Pre-bakes each book's static vertical spine (low-saturation cloth fill, subtle
/// cylindrical highlight/shadow, French groove lines, paper micro-grain, binding bands,
/// and upright vertical CJK / clockwise 90° Latin typography) into a single GPU texture.
@MainActor
enum ShelfSpineTextureCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 140
        return c
    }()

    static func texture(
        for book: Book,
        baseColor: UIColor,
        width: CGFloat,
        height: CGFloat,
        dark: Bool
    ) -> UIImage {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        baseColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let colorKey = "\(Int((r * 255).rounded()))-\(Int((g * 255).rounded()))-\(Int((b * 255).rounded()))"
        let key = "\(book.id.rawValue.uuidString)-\(Int((width * 2).rounded()))x\(Int(height.rounded()))-\(colorKey)-\(dark ? 1 : 0)-\(book.title.hashValue)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let size = CGSize(width: max(1, width), height: max(1, height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false

        let baked = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // Gently settle spine brightness in dark mode so it harmonizes with charcoal wood.
            let spineFill = adjustedSpineColor(baseColor, dark: dark)
            let clipPath = UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: [.topLeft, .topRight],
                cornerRadii: CGSize(width: 2.5, height: 2.5)
            )
            clipPath.addClip()

            // 1. Base cloth fill
            spineFill.setFill()
            cg.fill(rect)

            // 2. Subtle cylindrical spine curvature lighting (left catchlight -> right shadow)
            let lightingColors: [CGColor] = [
                UIColor.white.withAlphaComponent(dark ? 0.08 : 0.12).cgColor,
                UIColor.white.withAlphaComponent(dark ? 0.03 : 0.05).cgColor,
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(dark ? 0.24 : 0.14).cgColor,
            ]
            let lightingLocations: [CGFloat] = [0.0, 0.16, 0.62, 1.0]
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: lightingColors as CFArray,
                locations: lightingLocations
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: 0),
                    options: []
                )
            }

            // 3. Matte bookcloth micro-grain
            cg.saveGState()
            cg.setAlpha(dark ? 0.26 : 0.38)
            BookPaperGrain.tile.drawAsPattern(in: rect)
            cg.restoreGState()

            // 4. Hardcover hinge French groove seams along left/right edges
            cg.setFillColor(UIColor.black.withAlphaComponent(dark ? 0.30 : 0.15).cgColor)
            cg.fill(CGRect(x: 2.5, y: 0, width: 0.75, height: size.height))
            cg.fill(CGRect(x: size.width - 3.25, y: 0, width: 0.75, height: size.height))

            // 5. Contrast-checked ink color (WCAG AA >= 4.5:1)
            let inkColor = spineInkColor(on: spineFill, dark: dark)

            // 6. Quiet top & bottom hardcover binding lines
            let topBandY: CGFloat = 11
            let bottomBandY: CGFloat = size.height - 13
            cg.setFillColor(inkColor.withAlphaComponent(0.22).cgColor)
            cg.fill(CGRect(x: 4.5, y: topBandY, width: max(1, size.width - 9), height: 0.75))
            cg.fill(CGRect(x: 4.5, y: bottomBandY, width: max(1, size.width - 9), height: 0.75))

            // 7. Spine title typography: upright vertical for CJK, clockwise 90° for Latin
            let textTop = topBandY + 9
            let textBottom = bottomBandY - 9
            let textRect = CGRect(
                x: 4,
                y: textTop,
                width: max(1, size.width - 8),
                height: max(1, textBottom - textTop)
            )
            drawSpineTitle(book.title, in: textRect, spineWidth: size.width, inkColor: inkColor, cg: cg)

            // 8. Crisp 0.5pt top & side edge definition
            cg.setStrokeColor(UIColor.black.withAlphaComponent(dark ? 0.35 : 0.14).cgColor)
            cg.setLineWidth(0.5)
            cg.addPath(clipPath.cgPath)
            cg.strokePath()
        }

        cache.setObject(baked, forKey: key)
        return baked
    }

    private static func adjustedSpineColor(_ color: UIColor, dark: Bool) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        if dark {
            return UIColor(hue: h, saturation: min(0.42, s * 0.82), brightness: min(0.36, max(0.16, b * 0.80)), alpha: 1)
        } else {
            return UIColor(hue: h, saturation: min(0.50, s), brightness: min(0.62, max(0.22, b)), alpha: 1)
        }
    }

    private static func spineInkColor(on background: UIColor, dark: Bool) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        background.getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = PaletteRGB(
            red: Double(r), green: Double(g), blue: Double(b)
        ).relativeLuminance
        if luminance > 0.36 {
            // Sumi ink on lighter bookcloth
            return UIColor(red: 0.141, green: 0.137, blue: 0.125, alpha: 0.90)
        } else {
            // Anti-halation warm off-white in light mode, strict neutral in dark mode
            return dark
                ? UIColor(white: 0.894, alpha: 0.92)
                : UIColor(red: 0.925, green: 0.914, blue: 0.894, alpha: 0.92)
        }
    }

    private static func drawSpineTitle(
        _ title: String,
        in rect: CGRect,
        spineWidth: CGFloat,
        inkColor: UIColor,
        cg: CGContext
    ) {
        let orientation = BookSpineTextOrientation.orientation(for: title)
        switch orientation {
        case .verticalUpright:
            drawVerticalUprightTitle(title, in: rect, spineWidth: spineWidth, inkColor: inkColor)
        case .rotatedClockwise:
            drawRotatedLatinTitle(title, in: rect, inkColor: inkColor, cg: cg)
        }
    }

    private static func drawVerticalUprightTitle(
        _ rawTitle: String,
        in rect: CGRect,
        spineWidth: CGFloat,
        inkColor: UIColor
    ) {
        let display = BookSpineTextOrientation.verticalDisplayTitle(for: rawTitle)
        let tokens = tokenizeVerticalDisplay(display)
        guard !tokens.isEmpty else { return }

        let fontSize: CGFloat = spineWidth >= 40 ? 13 : 12
        let font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
        let compactFont = UIFont.systemFont(ofSize: max(9.5, fontSize - 2), weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inkColor,
        ]
        let compactAttrs: [NSAttributedString.Key: Any] = [
            .font: compactFont,
            .foregroundColor: inkColor,
        ]

        let glyphStep = fontSize + 2.2
        let maxSlots = max(1, Int(floor(rect.height / glyphStep)))
        let needsEllipsis = tokens.count > maxSlots
        let visibleCount = needsEllipsis ? max(1, maxSlots - 1) : tokens.count

        var y = rect.minY
        for idx in 0..<visibleCount {
            let token = tokens[idx]
            let tokenAttrs = token.count > 1 ? compactAttrs : attrs
            let ns = token as NSString
            let measured = ns.size(withAttributes: tokenAttrs)
            let drawX = rect.midX - measured.width / 2
            let drawY = y + (glyphStep - measured.height) / 2
            ns.draw(at: CGPoint(x: drawX, y: drawY), withAttributes: tokenAttrs)
            y += glyphStep
        }

        if needsEllipsis {
            let ellipsis = "⋮" as NSString
            let measured = ellipsis.size(withAttributes: attrs)
            ellipsis.draw(
                at: CGPoint(x: rect.midX - measured.width / 2, y: y + (glyphStep - measured.height) / 2),
                withAttributes: attrs
            )
        }
    }

    /// Groups short consecutive ASCII/digit runs (2–3 chars such as "AI", "iOS", "20")
    /// into a single upright cluster so mixed CJK/Latin titles read cleanly vertically.
    private static func tokenizeVerticalDisplay(_ text: String) -> [String] {
        var tokens: [String] = []
        var asciiBuffer = ""

        func flushASCII() {
            guard !asciiBuffer.isEmpty else { return }
            if asciiBuffer.count <= 3 {
                tokens.append(asciiBuffer)
            } else {
                for char in asciiBuffer {
                    tokens.append(String(char))
                }
            }
            asciiBuffer.removeAll(keepingCapacity: true)
        }

        for char in text {
            if char.isWhitespace {
                flushASCII()
                continue
            }
            if char.isASCII && (char.isLetter || char.isNumber) {
                asciiBuffer.append(char)
            } else {
                flushASCII()
                tokens.append(String(char))
            }
        }
        flushASCII()
        return tokens
    }

    private static func drawRotatedLatinTitle(
        _ title: String,
        in rect: CGRect,
        inkColor: UIColor,
        cg: CGContext
    ) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .left
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: inkColor,
            .kern: 0.25,
            .paragraphStyle: style,
        ]
        let ns = title.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
        let lineHeight = ("Ag" as NSString).size(withAttributes: attrs).height

        cg.saveGState()
        cg.translateBy(x: rect.midX, y: rect.minY)
        cg.rotate(by: .pi / 2)
        let drawRect = CGRect(x: 0, y: -lineHeight / 2, width: rect.height, height: lineHeight)
        ns.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs, context: nil)
        cg.restoreGState()
    }
}

/// Renders one physical book spine on a wooden bookcase tier.
/// Supports resting state, last-read subtle pull-out cue, empty recessed slot
/// (when extracted to focus or lifted for drag), and search/new-import indicator arrow.
struct BookSpineView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let book: Book
    let spineWidth: CGFloat
    let spineHeight: CGFloat
    let baseColor: UIColor
    let progress: Double
    let isLastRead: Bool
    let isHiddenInSlot: Bool
    let isHighlighted: Bool
    let hasPendingReflection: Bool
    let rowNumber: Int
    let columnNumber: Int

    @State private var arrowFloating = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack(alignment: .bottom) {
            if isHiddenInSlot {
                recessedEmptySlot
            } else {
                physicalSpine
            }
        }
        .frame(width: spineWidth, height: spineHeight, alignment: .bottom)
        .overlay(alignment: .top) {
            if isHighlighted, !isHiddenInSlot {
                locatorArrow
                    .offset(y: -20 + (arrowFloating ? 3 : -2))
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .onAppear {
            if isHighlighted, !reduceMotion {
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    arrowFloating = true
                }
            }
        }
        .onChange(of: isHighlighted) { _, highlighted in
            if highlighted, !reduceMotion {
                arrowFloating = false
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    arrowFloating = true
                }
            } else {
                arrowFloating = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(accessibilityStatus)
        .accessibilityHint("轻点从书架抽出查看封面，长按可拖动到其他书架层")
    }

    private var physicalSpine: some View {
        let texture = ShelfSpineTextureCache.texture(
            for: book,
            baseColor: baseColor,
            width: spineWidth,
            height: spineHeight,
            dark: isDark
        )
        return ZStack(alignment: .bottom) {
            // Soft contact shadow right along the wooden plank top
            Ellipse()
                .fill(Color.black.opacity(isDark ? 0.50 : 0.22))
                .frame(width: spineWidth * 0.96, height: isLastRead ? 6 : 4)
                .blur(radius: isLastRead ? 2.5 : 1.5)
                .offset(y: isLastRead ? 2.5 : 1.5)

            Image(uiImage: texture)
                .resizable()
                .interpolation(.high)
                .frame(width: spineWidth, height: spineHeight)
                .overlay(alignment: .bottom) {
                    if progress > 0 {
                        progressHairline
                    }
                }
                .overlay(alignment: .top) {
                    if hasPendingReflection {
                        pendingRibbonTip
                    }
                }
                .overlay {
                    if isHighlighted {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .stroke(ShelfWoodPalette.locatorAccent(dark: isDark).opacity(0.75), lineWidth: 1.5)
                            .padding(-1)
                    }
                }
                .shadow(
                    color: Color.black.opacity(isLastRead ? (isDark ? 0.55 : 0.24) : 0),
                    radius: isLastRead ? 6 : 0,
                    x: 0,
                    y: isLastRead ? 3 : 0
                )
                .scaleEffect(isLastRead ? 1.035 : 1.0, anchor: .bottom)
                .offset(y: isLastRead ? -6 : 0)
        }
    }

    private var recessedEmptySlot: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(ShelfWoodPalette.slotRecessFill(dark: isDark))
            // Soft cast shadows from left and right neighboring books into the empty gap
            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(isDark ? 0.42 : 0.14), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: min(8, spineWidth * 0.25))
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [.clear, Color.black.opacity(isDark ? 0.34 : 0.11)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: min(8, spineWidth * 0.25))
            }
        }
        .frame(width: spineWidth, height: spineHeight)
    }

    private var progressHairline: some View {
        let trackWidth = max(12, spineWidth - 11)
        let clamped = min(1, max(0.06, progress))
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.22))
                .frame(width: trackWidth, height: 2)
            Capsule()
                .fill(Color.white.opacity(0.82))
                .frame(width: trackWidth * clamped, height: 2)
        }
        .padding(.bottom, 6)
        .accessibilityHidden(true)
    }

    private var pendingRibbonTip: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 1.5,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 1.5
        )
        .fill(ShelfWoodPalette.locatorAccent(dark: isDark))
        .frame(width: 4, height: 8)
        .offset(y: -6)
        .accessibilityHidden(true)
    }

    private var locatorArrow: some View {
        VStack(spacing: 1) {
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ShelfWoodPalette.locatorAccent(dark: isDark))
                .shadow(color: Color.black.opacity(isDark ? 0.6 : 0.15), radius: 2, y: 1)
        }
        .accessibilityHidden(true)
    }

    private var accessibilityTitle: String {
        if let author = book.author, !author.isEmpty {
            return "\(book.title)，\(author)"
        }
        return book.title
    }

    private var accessibilityStatus: String {
        var parts: [String] = ["第 \(rowNumber) 层，第 \(columnNumber) 本"]
        if isLastRead {
            parts.append("上次正在读")
        }
        if progress > 0 {
            parts.append("已读 \(Int((progress * 100).rounded()))%")
        } else {
            parts.append("未开始阅读")
        }
        if hasPendingReflection {
            parts.append("有待补写的想法")
        }
        return parts.joined(separator: "，")
    }
}
