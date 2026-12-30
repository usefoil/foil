import SwiftUI

struct FoilSurface: View {
    let palette: FoilPalette
    var sidebar = false

    var body: some View {
        if palette.flat {
            sidebar ? palette.subtle : palette.paper
        } else {
            LinearGradient(colors: palette.surfaceColors, startPoint: .leading, endPoint: .trailing)
                .overlay {
                    if palette.finish == .brushed {
                        Canvas { context, size in
                            var grain = Path()
                            for y in stride(from: 0.25, to: size.height, by: 2) {
                                grain.move(to: CGPoint(x: 0, y: y))
                                grain.addLine(to: CGPoint(x: size.width, y: y))
                            }
                            context.stroke(grain, with: .color(.black.opacity(palette.grainOpacity)), lineWidth: 0.5)
                        }
                    } else if palette.finish == .folded {
                        let colors = palette.surfaceColors
                        AngularGradient(stops: [
                            .init(color: colors[0], location: 0),
                            .init(color: colors[1], location: 0.21),
                            .init(color: colors[2], location: 0.21),
                            .init(color: colors[1], location: 0.47),
                            .init(color: colors[0], location: 0.47),
                            .init(color: colors[1], location: 0.75),
                            .init(color: colors[2], location: 0.75),
                            .init(color: colors[1], location: 1)
                        ], center: UnitPoint(x: 0.68, y: 0.55))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
