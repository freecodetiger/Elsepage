import AppInfrastructure
import SwiftUI
import UIKit

enum ElsepageIconButtonRole: String, CaseIterable, Identifiable {
    case surface
    case plain
    case filled
    case destructive

    var id: String { rawValue }

    var fill: Color {
        switch self {
        case .surface: ElsepageColor.surface
        case .plain: .clear
        case .filled: ElsepageColor.accent
        case .destructive: ElsepageColor.danger
        }
    }

    var foreground: Color {
        switch self {
        case .surface, .plain: ElsepageColor.textPrimary
        case .filled, .destructive: ElsepageColor.onAccent
        }
    }

    var hasBorder: Bool { self == .surface }
}

/// Circular icon button used in the reader chrome and onboarding header.
/// A11Y-01: the frame scales with Dynamic Type (@ScaledMetric) so the touch
/// target keeps up with the icon; A11Y-03: the base is the 44pt HIG minimum.
struct ElsepageIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    var role: ElsepageIconButtonRole
    var isEnabled: Bool
    var isLoading: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = AccessibilityMetrics.minimumTapTargetSide

    init(
        systemName: String,
        accessibilityLabel: String,
        role: ElsepageIconButtonRole = .surface,
        isEnabled: Bool = true,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.accessibilityLabel = accessibilityLabel
        self.role = role
        self.isEnabled = isEnabled
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(role.foreground)
                } else {
                    Image(systemName: systemName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(role.foreground)
                }
            }
            .frame(width: side, height: side)
            .background(role.fill, in: Circle())
            .overlay {
                if role.hasBorder {
                    Circle().stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .opacity(isEnabled ? (isLoading ? ElsepageState.loadingOpacity : 1) : ElsepageState.disabledOpacity)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isLoading ? "加载中" : "")
    }
}

extension View {
    /// A11Y-03: expands the hit-tested area to at least the 44×44pt HIG minimum
    /// without changing what is drawn. Apply to plain-style icon buttons whose
    /// visual glyph is smaller than the minimum target.
    func elsepageTapTarget() -> some View {
        frame(
            minWidth: AccessibilityMetrics.minimumTapTargetSide,
            minHeight: AccessibilityMetrics.minimumTapTargetSide
        )
        .contentShape(Rectangle())
    }
}

enum ElsepageBookCoverMetrics {
    static let width: CGFloat = 100
    static let height: CGFloat = 150
    /// Covers are always 2:3, regardless of the artwork's own aspect.
    static let aspectRatio: CGFloat = 2 / 3
    static let cornerRadius = ElsepageRadius.card
    static let shadowColor = ElsepageShadow.cover.color
    static let shadowRadius = ElsepageShadow.cover.radius
    static let shadowY = ElsepageShadow.cover.y

    /// Stable cross-launch deterministic seed derived from a book's UUID bytes
    /// (unlike `UUID.hashValue`, which randomizes per process launch).
    static func seed(for id: UUID) -> Int {
        Int(id.uuid.0)
    }

    static func uiColors(seed: Int) -> (UIColor, UIColor) {
        let palettes: [(UIColor, UIColor)] = [
            (UIColor(red: 0.25, green: 0.29, blue: 0.25, alpha: 1), UIColor(red: 0.39, green: 0.45, blue: 0.38, alpha: 1)),
            (UIColor(red: 0.36, green: 0.22, blue: 0.18, alpha: 1), UIColor(red: 0.57, green: 0.37, blue: 0.30, alpha: 1)),
            (UIColor(red: 0.31, green: 0.29, blue: 0.20, alpha: 1), UIColor(red: 0.49, green: 0.46, blue: 0.34, alpha: 1)),
            (UIColor(red: 0.21, green: 0.28, blue: 0.29, alpha: 1), UIColor(red: 0.38, green: 0.47, blue: 0.47, alpha: 1)),
        ]
        return palettes[Int(seed.magnitude % UInt(palettes.count))]
    }

    static func palette(seed: Int) -> [Color] {
        let pair = uiColors(seed: seed)
        return [Color(uiColor: pair.0), Color(uiColor: pair.1)]
    }
}

struct ElsepageBookCover: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let image: UIImage?
    let title: String
    let author: String?
    let seed: Int
    let showsShadow: Bool
    let cornerRadius: CGFloat
    /// Rendered width; height follows the 2:3 cover ratio unless `height` is
    /// explicitly supplied (mini notebook covers use the editorial 34×48 / 42×60
    /// proportion). A resizable `Image` reports its own pixel size as ideal size,
    /// so the box is stated explicitly.
    let width: CGFloat
    let fixedHeight: CGFloat?
    let shadowOverride: ElsepageShadow?

    init(
        image: UIImage?,
        title: String,
        author: String?,
        seed: Int,
        showsShadow: Bool = true,
        width: CGFloat,
        cornerRadius: CGFloat = ElsepageBookCoverMetrics.cornerRadius,
        height: CGFloat? = nil,
        shadow: ElsepageShadow? = nil
    ) {
        self.image = image
        self.title = title
        self.author = author
        self.seed = seed
        self.showsShadow = showsShadow
        self.width = width
        self.cornerRadius = cornerRadius
        self.fixedHeight = height
        self.shadowOverride = shadow
    }

    private var size: CGSize {
        CGSize(width: width, height: fixedHeight ?? width / ElsepageBookCoverMetrics.aspectRatio)
    }

    private var resolvedShadow: ElsepageShadow {
        showsShadow ? (shadowOverride ?? .cover) : .none
    }

    /// A real cover already carries its own title and artwork; stamping the EPUB
    /// metadata over it only fights the art (titles are frequently a concatenated
    /// multi-book string). The label is reserved for the generated placeholder.
    private var titleFont: Font {
        let size = min(16.5, max(11.5, width * 0.105))
        return .system(size: size, weight: .regular, design: .default)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(titleFont)
                .tracking(0.7)
                .lineLimit(2)
                .minimumScaleFactor(0.65)
            if let author, !author.isEmpty, width >= 140 {
                Text(author)
                    .font(.system(size: 10.5, weight: .regular))
                    .tracking(0.4)
                    .lineLimit(1)
                    .opacity(0.64)
            }
        }
        .foregroundStyle(Color(white: 0.97).opacity(0.92))
        .padding(.horizontal, max(10, width * 0.085))
        .padding(.vertical, max(12, width * 0.095))
    }

    @ViewBuilder
    private var artwork: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(
                    colors: ElsepageBookCoverMetrics.palette(seed: seed),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(uiImage: EditorialCoverMotifCache.image(variant: abs(seed) % 4))
                    .resizable()
                    .scaledToFill()
                    .allowsHitTesting(false)
            }
        }
    }

    var body: some View {
        // The canonical fill recipe, with every size stated explicitly. Nothing
        // here negotiates with the parent: the artwork gets the full 2:3 box and
        // is clipped to it, and the label rides in a bottom-leading overlay that
        // cannot change the box either.
        ZStack(alignment: .bottomLeading) {
            artwork
                .frame(width: size.width, height: size.height)
                .clipped()
            // Subtle matte paper grain & spine hinge seam on standalone grid covers
            // using direct hardware Alpha blending (zero offscreen blend pass).
            if showsShadow {
                Image(uiImage: BookPaperGrain.tile)
                    .resizable(resizingMode: .tile)
                    .opacity(image == nil ? 0.45 : 0.22)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.22), location: 0.0),
                            .init(color: .white.opacity(0.12), location: 0.35),
                            .init(color: .black.opacity(0.16), location: 0.62),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: min(8, width * 0.07))
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
            // The generated cover label is decorative repetition of the title
            // below it. At accessibility sizes or miniature thumbnail widths it
            // cannot fit the fixed 2:3 box and breaks mid-word, so let the
            // geometric print-edition artwork stand cleanly on its own.
            if image == nil, width >= 64, !dynamicTypeSize.isAccessibilitySize { label }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay {
            if showsShadow {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.24), .black.opacity(0.16)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.5
                    )
            }
        }
        .shadow(
            color: resolvedShadow.color,
            radius: resolvedShadow.radius,
            y: resolvedShadow.y
        )
        .accessibilityHidden(true)
    }
}




/// Pre-rendered modernist print-edition motif sprites cached once at launch
/// so coverless EPUBs draw a single GPU texture instead of live Canvas paths
/// on every shelf swipe or grid scroll frame.
enum EditorialCoverMotifCache {
    static let sprites: [UIImage] = (0..<4).map(render)

    static func image(variant: Int) -> UIImage {
        sprites[abs(variant) % sprites.count]
    }

    private static func render(variant: Int) -> UIImage {
        let size = CGSize(width: 240, height: 360)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let w = size.width
            let h = size.height
            let stroke = UIColor.white.withAlphaComponent(0.18).cgColor
            let softFill = UIColor.white.withAlphaComponent(0.08).cgColor

            switch variant {
            case 0:
                let origin = CGPoint(x: w * 0.86, y: h * 0.24)
                cg.setStrokeColor(stroke)
                cg.setLineWidth(1.0)
                for factor in [0.24, 0.42, 0.62] as [CGFloat] {
                    let r = w * factor
                    cg.strokeEllipse(in: CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2))
                }
                let discR = w * 0.17
                cg.setFillColor(softFill)
                cg.fillEllipse(in: CGRect(x: origin.x - discR, y: origin.y - discR, width: discR * 2, height: discR * 2))
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.14).cgColor)
                cg.setLineWidth(0.8)
                cg.move(to: CGPoint(x: w * 0.12, y: h * 0.66))
                cg.addLine(to: CGPoint(x: w * 0.88, y: h * 0.66))
                cg.strokePath()

            case 1:
                let plate = CGRect(x: w * 0.12, y: h * 0.11, width: w * 0.76, height: h * 0.48)
                let path = UIBezierPath(roundedRect: plate, cornerRadius: 3)
                cg.setFillColor(softFill)
                cg.addPath(path.cgPath)
                cg.fillPath()
                cg.setStrokeColor(stroke)
                cg.setLineWidth(0.9)
                cg.addPath(path.cgPath)
                cg.strokePath()
                let innerDisc = CGRect(x: w * 0.34, y: h * 0.23, width: w * 0.32, height: w * 0.32)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.10).cgColor)
                cg.fillEllipse(in: innerDisc)

            case 2:
                let archW = w * 0.56
                let archH = h * 0.44
                let left = (w - archW) / 2
                let top = h * 0.14
                let arch = UIBezierPath()
                arch.move(to: CGPoint(x: left, y: top + archH))
                arch.addLine(to: CGPoint(x: left, y: top + archW / 2))
                arch.addArc(
                    withCenter: CGPoint(x: left + archW / 2, y: top + archW / 2),
                    radius: archW / 2,
                    startAngle: .pi,
                    endAngle: 0,
                    clockwise: true
                )
                arch.addLine(to: CGPoint(x: left + archW, y: top + archH))
                arch.close()
                cg.setFillColor(softFill)
                cg.addPath(arch.cgPath)
                cg.fillPath()
                cg.setStrokeColor(stroke)
                cg.setLineWidth(1.0)
                cg.addPath(arch.cgPath)
                cg.strokePath()

            default:
                let r = w * 0.25
                let center = CGPoint(x: w * 0.54, y: h * 0.34)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.11).cgColor)
                cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                let ring = r * 1.38
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.12).cgColor)
                cg.setLineWidth(0.85)
                cg.strokeEllipse(in: CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2))
                cg.setStrokeColor(stroke)
                cg.setLineWidth(0.9)
                cg.move(to: CGPoint(x: w * 0.14, y: h * 0.64))
                cg.addLine(to: CGPoint(x: w * 0.86, y: h * 0.64))
                cg.strokePath()
            }
        }
    }
}

/// The native-looking search field used below or inside floating glass chrome.
struct ElsepageSearchField: View {
    @Binding var text: String
    let prompt: String
    /// Focus on appear, for fields revealed by an icon tap rather than a tap
    /// on the field itself.
    var autoFocus: Bool = false
    var showsBackground: Bool = true
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.elsepageTextSecondary)
            TextField(
                "",
                text: $text,
                prompt: Text(prompt).foregroundStyle(Color.elsepageTextSecondary)
            )
            .font(.body)
            .foregroundStyle(Color.elsepageTextPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($isFocused)
            .onSubmit { isFocused = false }
            .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.elsepageTextTertiary)
                        // The glyph was a 16pt tap target; the row is the
                        // control and the clear action gets the full 44pt.
                        .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: ElsepageSpacing.fieldMinHeight)
        .background {
            if showsBackground {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
            }
        }
        .onAppear {
            guard autoFocus else { return }
            // The field is not in the responder chain on the same run-loop turn
            // it is inserted, so focus has to wait one tick.
            DispatchQueue.main.async { isFocused = true }
        }
    }
}

/// Applies native iOS 26 interactive Liquid Glass (with material & Reduce
/// Transparency fallbacks) to floating root-level chrome controls across
/// 书架, 想法, and 我的.
private struct ElsepageFloatingGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(ElsepageColor.surface, in: shape)
                .overlay(shape.stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(ElsepageColor.border.opacity(0.6), lineWidth: ElsepageBorder.hairline))
                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 3)
        }
    }
}

extension View {
    func elsepageFloatingGlass<S: Shape>(_ shape: S) -> some View {
        modifier(ElsepageFloatingGlass(shape: shape))
    }
}

/// Shared 44×44 circular floating Liquid Glass icon button used in top corners
/// of root screens and full-bleed detail views.
struct ElsepageFloatingGlassButton: View {
    let systemName: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ElsepageColor.accent)
                .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .elsepageFloatingGlass(Circle())
        .accessibilityLabel(accessibilityLabel)
    }
}
