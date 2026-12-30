import SwiftUI

struct FoilThemePicker: View {
    let preference: FoilThemePreference
    @Environment(\.foilPalette) private var palette
    @State private var isPresented = false
    @FocusState private var hasFocus: Bool

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack {
                Text("Theme")
                Spacer(minLength: 8)
                HStack(spacing: 7) {
                    FoilSwatch(palette: palette)
                    Text(preference.finish.name).font(.body.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.bold())
                        .foregroundStyle(palette.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(palette.subtle, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.outline) }
            }
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text)
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(
                hasFocus ? palette.text : palette.outline, lineWidth: hasFocus ? 2 : 1
            ).allowsHitTesting(false)
        }
        .focusable()
        .focused($hasFocus)
        .onKeyPress(.space) {
            isPresented = true
            return .handled
        }
        .accessibilityIdentifier("settings.general.theme")
        .accessibilityLabel("Theme")
        .accessibilityValue(preference.finish.name)
        .accessibilityHint("Choose a finish for Foil")
        .popover(isPresented: $isPresented, attachmentAnchor: .point(UnitPoint(x: 0.8, y: 1)), arrowEdge: .bottom) {
            FoilThemeChoices(preference: preference) { isPresented = false }
                .foilAppearance(preference)
        }
        .onChange(of: isPresented) { _, presented in
            if !presented {
                Task { @MainActor in
                    await Task.yield()
                    if !isPresented { hasFocus = true }
                }
            }
        }
    }
}

struct FoilThemeChoices: View {
    let preference: FoilThemePreference
    let dismiss: () -> Void
    @Environment(\.foilPalette) private var palette
    @FocusState private var focused: FoilFinish?
    @State private var hovered: FoilFinish?

    var body: some View {
        VStack(spacing: 1) {
            ForEach(FoilFinish.allCases) { finish in
                let selected = preference.finish == finish
                Button {
                    choose(finish)
                } label: {
                    HStack(spacing: 12) {
                        FoilControlPreview(palette: FoilPalette(
                            finish: finish, scheme: palette.scheme, contrast: palette.contrast
                        ))
                        Text(finish.name)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                            .fontWeight(selected ? .bold : .medium)
                        Spacer(minLength: 4)
                        if selected {
                            Image(systemName: "checkmark").fontWeight(.bold)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .background(selected || hovered == finish ? palette.subtle : palette.paper,
                                in: .rect(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focused, equals: finish)
                .onHover { inside in
                    if inside { hovered = finish } else if hovered == finish { hovered = nil }
                }
                .overlay {
                    if focused == finish {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(palette.outline, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(finish.name)
                .accessibilityIdentifier("settings.theme.\(finish.rawValue)")
                .accessibilityValue(selected ? "Selected" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(6)
        .frame(width: 270)
        .foregroundStyle(palette.text)
        .background(palette.paper)
        .onAppear { focused = preference.finish }
        .onExitCommand(perform: dismiss)
        .onKeyPress(.return) {
            choose(focused ?? preference.finish)
            return .handled
        }
        .onMoveCommand { direction in
            guard direction == .up || direction == .down else { return }
            let choices = FoilFinish.allCases
            guard let index = choices.firstIndex(of: focused ?? preference.finish) else { return }
            focused = choices[(index + (direction == .up ? -1 : 1) + choices.count) % choices.count]
        }
    }

    func choose(_ finish: FoilFinish) {
        preference.finish = finish
        dismiss()
    }
}

private struct FoilSwatch: View {
    let palette: FoilPalette
    var body: some View {
        ZStack {
            if palette.finish == .system {
                palette.controlTint
            } else if palette.finish == .ink {
                LinearGradient(stops: [
                    .init(color: palette.paper, location: 0.49),
                    .init(color: palette.text, location: 0.5)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                FoilSurface(palette: palette)
            }
        }
        .frame(width: 17, height: 17)
        .clipShape(.circle)
        .overlay { Circle().strokeBorder(palette.text) }
        .accessibilityHidden(true)
    }
}

private struct FoilControlPreview: View {
    let palette: FoilPalette

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform")
                .font(.callout.bold())
                .foregroundStyle(palette.headerText)
            Image(systemName: "mic.fill")
                .font(.caption2)
                .frame(width: 18, height: 18)
                .foregroundStyle(palette.actionText)
                .background {
                    if palette.finish == .chrome && !palette.flat {
                        AngularGradient(colors: palette.actionColors, center: .center).clipShape(.circle)
                    } else {
                        FoilActionSurface(palette: palette).clipShape(.circle)
                    }
                }
        }
        .frame(width: 55, height: 30)
        .background { FoilSurface(palette: palette) }
        .clipShape(.rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.outline) }
        .accessibilityHidden(true)
    }
}
