import SwiftUI

/// The paper and metal faces are static. Each draws from the exact colors used
/// by the palette contrast tests, including the ends of every facet.
struct FoilSurface: View {
    let palette: FoilPalette
    var sidebar = false

    var body: some View {
        Group {
            if palette.flat {
                sidebar ? palette.subtle : palette.paper
            } else {
                switch palette.finish {
                case .ink, .system:
                    palette.paper
                case .brushed:
                    LinearGradient(colors: palette.surfaceColors, startPoint: .leading, endPoint: .trailing)
                        .overlay {
                            Canvas { context, size in
                                var grain = Path()
                                for y in stride(from: 0.25, to: size.height, by: 2) {
                                    grain.move(to: CGPoint(x: 0, y: y))
                                    grain.addLine(to: CGPoint(x: size.width, y: y))
                                }
                                context.stroke(grain, with: .color(.black.opacity(palette.grainOpacity)), lineWidth: 0.5)
                            }
                        }
                case .folded:
                    FoilFacets(colors: palette.surfaceColors)
                        .overlay {
                            if sidebar {
                                LinearGradient(colors: [palette.subtle.opacity(0), palette.subtle],
                                               startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.78))
                            }
                        }
                case .chrome:
                    LinearGradient(colors: palette.surfaceColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FoilFacets: View {
    let colors: [Color]

    var body: some View {
        // Paired stops form sharp folds around an off-center point. A second
        // translucent layer adds crossing creases without introducing new colors.
        let positions: [CGFloat] = [0, 0.10, 0.10, 0.31, 0.31, 0.51, 0.51, 0.67, 0.67, 0.83, 0.83, 1]
        let stops = zip(colors, positions).map { Gradient.Stop(color: $0, location: $1) }
        AngularGradient(stops: stops, center: UnitPoint(x: 0.70, y: 0.49), angle: .degrees(139))
            .overlay {
                LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.28)
            }
    }
}

struct FoilActionSurface: View {
    let palette: FoilPalette

    var body: some View {
        Group {
            if palette.flat {
                palette.actionFill
            } else if palette.finish == .folded {
                FoilFacets(colors: palette.actionColors)
            } else {
                LinearGradient(colors: palette.actionColors, startPoint: .top, endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
