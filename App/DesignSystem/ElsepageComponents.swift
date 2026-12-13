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
    static let cornerRadius = ElsepageTheme.Radius.small
    static let shadowColor = ElsepageTheme.Shadow.coverColor
    static let shadowRadius = ElsepageTheme.Shadow.coverRadius
    static let shadowY = ElsepageTheme.Shadow.coverY

    static func palette(seed: Int) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.25, green: 0.29, blue: 0.25), Color(red: 0.39, green: 0.45, blue: 0.38)],
            [Color(red: 0.36, green: 0.22, blue: 0.18), Color(red: 0.57, green: 0.37, blue: 0.30)],
            [Color(red: 0.31, green: 0.29, blue: 0.20), Color(red: 0.49, green: 0.46, blue: 0.34)],
            [Color(red: 0.21, green: 0.28, blue: 0.29), Color(red: 0.38, green: 0.47, blue: 0.47)]
        ]
        return palettes[Int(seed.magnitude % UInt(palettes.count))]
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
    /// Rendered width; height always follows the 2:3 cover ratio. It is passed
    /// in rather than negotiated because a resizable `Image` reports its own
    /// pixel size as its ideal size — so a cover that is allowed to size itself
    /// inside a flexible grid cell comes out wider than the column, and
    /// `scaledToFill` then leaves the artwork sitting short in its own box.
    let width: CGFloat

    init(
        image: UIImage?,
        title: String,
        author: String?,
        seed: Int,
        showsShadow: Bool = true,
        width: CGFloat,
        cornerRadius: CGFloat = ElsepageBookCoverMetrics.cornerRadius
    ) {
        self.image = image
        self.title = title
        self.author = author
        self.seed = seed
        self.showsShadow = showsShadow
        self.width = width
        self.cornerRadius = cornerRadius
    }

    private var size: CGSize {
        CGSize(width: width, height: width / ElsepageBookCoverMetrics.aspectRatio)
    }

    /// A real cover already carries its own title and artwork; stamping the EPUB
    /// metadata over it only fights the art (titles are frequently a concatenated
    /// multi-book string). The label is reserved for the generated placeholder.
    private var titleFont: Font {
        let size = min(16.5, max(11.5, width * 0.105))
        return .system(size: size, weight: .medium, design: .serif)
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
                editorialPrintMotif(variant: abs(seed) % 4)
            }
        }
    }

    /// Deterministic modernist print-edition graphic for coverless EPUBs,
    /// shifting visual recognition from dense text toward shape and color.
    private func editorialPrintMotif(variant: Int) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let strokeColor = Color.white.opacity(0.18)
            let softFill = Color.white.opacity(0.08)

            switch variant {
            case 0:
                // Concentric editorial arcs radiating from upper-right.
                let origin = CGPoint(x: w * 0.86, y: h * 0.24)
                for factor in [0.24, 0.42, 0.62] as [CGFloat] {
                    let r = w * factor
                    let rect = CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(strokeColor), lineWidth: 0.8)
                }
                let discR = w * 0.17
                context.fill(
                    Path(ellipseIn: CGRect(x: origin.x - discR, y: origin.y - discR, width: discR * 2, height: discR * 2)),
                    with: .color(softFill)
                )
                var rule = Path()
                rule.move(to: CGPoint(x: w * 0.12, y: h * 0.66))
                rule.addLine(to: CGPoint(x: w * 0.88, y: h * 0.66))
                context.stroke(rule, with: .color(Color.white.opacity(0.14)), lineWidth: 0.6)

            case 1:
                // Swiss golden-ratio tonal horizon plate & registration line.
                let plate = CGRect(x: w * 0.12, y: h * 0.11, width: w * 0.76, height: h * 0.48)
                context.fill(Path(roundedRect: plate, cornerRadius: 2), with: .color(softFill))
                context.stroke(Path(roundedRect: plate, cornerRadius: 2), with: .color(strokeColor), lineWidth: 0.7)
                let innerDisc = CGRect(x: w * 0.34, y: h * 0.23, width: w * 0.32, height: w * 0.32)
                context.fill(Path(ellipseIn: innerDisc), with: .color(Color.white.opacity(0.10)))

            case 2:
                // Classical modernist arch framing quiet bookcloth space.
                let archW = w * 0.56
                let archH = h * 0.44
                let left = (w - archW) / 2
                let top = h * 0.14
                var arch = Path()
                arch.move(to: CGPoint(x: left, y: top + archH))
                arch.addLine(to: CGPoint(x: left, y: top + archW / 2))
                arch.addArc(
                    center: CGPoint(x: left + archW / 2, y: top + archW / 2),
                    radius: archW / 2,
                    startAngle: .degrees(180),
                    endAngle: .degrees(0),
                    clockwise: false
                )
                arch.addLine(to: CGPoint(x: left + archW, y: top + archH))
                arch.closeSubpath()
                context.fill(arch, with: .color(softFill))
                context.stroke(arch, with: .color(strokeColor), lineWidth: 0.8)

            default:
                // Serene tonal sun disc + minimal horizontal horizon bar.
                let r = w * 0.25
                let center = CGPoint(x: w * 0.54, y: h * 0.34)
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                    with: .color(Color.white.opacity(0.11))
                )
                let ring = r * 1.38
                context.stroke(
                    Path(ellipseIn: CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)),
                    with: .color(Color.white.opacity(0.12)),
                    lineWidth: 0.65
                )
                var band = Path()
                band.move(to: CGPoint(x: w * 0.14, y: h * 0.64))
                band.addLine(to: CGPoint(x: w * 0.86, y: h * 0.64))
                context.stroke(band, with: .color(strokeColor), lineWidth: 0.7)
            }
        }
        .allowsHitTesting(false)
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
            color: showsShadow ? ElsepageBookCoverMetrics.shadowColor : .clear,
            radius: showsShadow ? ElsepageBookCoverMetrics.shadowRadius : 0,
            y: showsShadow ? ElsepageBookCoverMetrics.shadowY : 0
        )
        .accessibilityHidden(true)
    }
}




/// The top row shared by 书架 / 想法 / 我的: the large title and the trailing
/// glass capsule on one line. The title no longer sits in a second row below
/// the toolbar; the content starts below the search field (if any).
struct ElsepageRootHeader<Actions: View>: View {
    let title: String
    let actions: Actions

    init(title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.largeTitle.bold())
                .foregroundStyle(Color.elsepageTextPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                actions
            }
            .frame(height: 44)
            .elsepageHeaderGlass()
        }
        .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
}

/// The native-looking search field used below the header. The system
/// `.searchable` bar is tied to the navigation bar, so the custom header owns
/// this field instead.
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

private struct HeaderGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color.elsepageSurface, in: Capsule())
                .overlay(Capsule().stroke(Color.elsepageBorder, lineWidth: 0.5))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.elsepageBorder.opacity(0.6), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 3)
        }
    }
}

private extension View {
    func elsepageHeaderGlass() -> some View {
        modifier(HeaderGlass())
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
                .foregroundStyle(ElsepageColor.textPrimary)
                .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .elsepageFloatingGlass(Circle())
        .accessibilityLabel(accessibilityLabel)
    }
}
