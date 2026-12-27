import PlayerCore
import SwiftUI

/// The Equalizer window (docs/research/android-ui.md B9): on/off, presets, preamp + 10 bands at ±15 dB,
/// Reset, and balance. Every change applies live through `PlayerController.setEqualizer`.
struct EqualizerView: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        let settings = player.equalizer
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Toggle("On", isOn: Binding(get: { settings.isEnabled }, set: { setEnabled($0) }))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("equalizer.enabled")
                Spacer()
                Picker("Preset", selection: Binding(get: { settings.presetID }, set: { selectPreset($0) })) {
                    Text("Custom").tag(String?.none)
                    Divider()
                    ForEach(EqualizerPreset.all) { preset in
                        Text(preset.name).tag(Optional(preset.id))
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("equalizer.preset")
                Button("Reset") { selectPreset(EqualizerPreset.flat.id) }
                    .disabled(settings.isFlat)
            }

            HStack(alignment: .top, spacing: 10) {
                scale
                band(
                    label: "Preamp", value: settings.preamp, range: EqualizerSettings.preampRange,
                    set: { value in update { $0.preamp = value } }
                )
                Divider().frame(height: 196)
                ForEach(EqualizerSettings.frequencies.indices, id: \.self) { index in
                    band(
                        label: Self.frequencyLabel(EqualizerSettings.frequencies[index]),
                        value: settings.gain(forBand: index), range: EqualizerSettings.gainRange,
                        set: { value in update { $0.setGain(value, forBand: index) } }
                    )
                }
            }
            .opacity(settings.isEnabled ? 1 : 0.6)

            BalanceRow()
        }
        .padding(20)
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "+15 dB / 0 dB / −15 dB" next to the sliders.
    private var scale: some View {
        VStack(alignment: .trailing) {
            Text("+15 dB")
            Spacer()
            Text("0 dB")
            Spacer()
            Text("−15 dB")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(height: 150)
        .padding(.top, 20)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func band(label: String, value: Float, range: ClosedRange<Float>, set: @escaping (Float) -> Void) -> some View {
        VStack(spacing: 6) {
            Text(Self.decibels(value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36) // 11 bands at 44 pt squeezed the dB scale out of the window
            EqualizerSlider(axis: .vertical, value: value, range: range, format: Self.decibels, onChange: set)
                .frame(width: 22, height: 150)
                .accessibilityLabel(label == "Preamp" ? String(localized: "Preamp") : String(localized: "\(label) Hz band"))
            Text(LocalizedStringKey(label))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Edits the settings; moving any slider turns the equalizer on (as in Music.app).
    private func update(_ change: (inout EqualizerSettings) -> Void) {
        var settings = player.equalizer
        change(&settings)
        if settings.preamp != player.equalizer.preamp || settings.gains != player.equalizer.gains {
            settings.isEnabled = true
        }
        player.setEqualizer(settings)
    }

    private func setEnabled(_ isOn: Bool) {
        var settings = player.equalizer
        settings.isEnabled = isOn
        player.setEqualizer(settings)
    }

    private func selectPreset(_ id: String?) {
        guard let id, let preset = EqualizerPreset.preset(id: id) else { return }
        var settings = player.equalizer
        settings.select(preset)
        settings.isEnabled = true
        player.setEqualizer(settings)
    }

    static func decibels(_ value: Float) -> String {
        let rounded = (value * 10).rounded() / 10
        let number = rounded.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
        return String(localized: "\(number) dB")
    }

    static func frequencyLabel(_ hertz: Float) -> String {
        hertz >= 1_000 ? "\(Int(hertz / 1_000))K" : "\(Int(hertz))"
    }
}

/// "Balance  L ——|—— R": snaps to centre within ±0.03; double-click centres.
private struct BalanceRow: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack(spacing: 8) {
            Text("Balance")
            Text("L").foregroundStyle(.secondary)
            EqualizerSlider(
                axis: .horizontal, value: player.balance, range: -1...1, step: 0.1, resolution: 0.01,
                format: Self.description, onChange: set
            )
            .frame(height: 22)
            .accessibilityLabel("Balance")
            .accessibilityIdentifier("equalizer.balance")
            Text("R").foregroundStyle(.secondary)
        }
        .frame(maxWidth: 360)
    }

    private func set(_ value: Float) {
        player.setBalance(abs(value) < 0.03 ? 0 : value)
    }

    static func description(_ balance: Float) -> String {
        let left = Int(((balance > 0 ? 1 - balance : 1) * 100).rounded())
        let right = Int(((balance < 0 ? 1 + balance : 1) * 100).rounded())
        return String(localized: "Left \(left)%, right \(right)%")
    }
}

/// A slider for equalizer bands (vertical) and balance (horizontal): drag to set, double-click to reset
/// to the neutral value, arrow keys and VoiceOver adjust by `step`. The fill runs from neutral to the value.
/// Custom rather than `Slider` so double-click reliably resets (a native slider consumes the clicks).
private struct EqualizerSlider: View {
    enum Axis { case vertical, horizontal }

    let axis: Axis
    let value: Float
    let range: ClosedRange<Float>
    var neutral: Float = 0
    var step: Float = 1
    /// Drag positions snap to this grid.
    var resolution: Float = 0.5
    let format: (Float) -> String
    let onChange: (Float) -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { geometry in
            let length = axis == .vertical ? geometry.size.height : geometry.size.width
            let knob: CGFloat = 14
            let position = offset(of: value, length: length, knob: knob)
            let neutralPosition = offset(of: neutral, length: length, knob: knob)
            ZStack(alignment: axis == .vertical ? .top : .leading) {
                track
                fill(from: min(position, neutralPosition), length: abs(neutralPosition - position))
                Circle()
                    .fill(.background)
                    .overlay(Circle().strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(x: axis == .horizontal ? position - knob / 2 : 0, y: axis == .vertical ? position - knob / 2 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let point = axis == .vertical ? drag.location.y : drag.location.x
                    onChange(self.value(at: point, length: length, knob: knob))
                }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onChange(neutral) })
        }
        .accessibilityElement()
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: nudge(1)
            case .decrement: nudge(-1)
            @unknown default: break
            }
        }
        .focusable()
        .onMoveCommand { direction in
            switch (axis, direction) {
            case (.vertical, .up), (.horizontal, .right): nudge(1)
            case (.vertical, .down), (.horizontal, .left): nudge(-1)
            default: break
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
    }

    private var track: some View {
        Capsule()
            .fill(.quaternary)
            .frame(width: axis == .vertical ? 4 : nil, height: axis == .horizontal ? 4 : nil)
            .frame(maxWidth: axis == .horizontal ? .infinity : nil, maxHeight: axis == .vertical ? .infinity : nil)
    }

    private func fill(from start: CGFloat, length: CGFloat) -> some View {
        Rectangle()
            .fill(Color.accentColor)
            .frame(width: axis == .vertical ? 4 : length, height: axis == .vertical ? length : 4)
            .offset(x: axis == .horizontal ? start : 0, y: axis == .vertical ? start : 0)
    }

    private func nudge(_ direction: Float) {
        let stepped = ((value / step).rounded() + direction) * step
        onChange(min(max(stepped, range.lowerBound), range.upperBound))
    }

    /// Distance from the start of the track (the top is the maximum when vertical).
    private func offset(of value: Float, length: CGFloat, knob: CGFloat) -> CGFloat {
        let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
        return knob / 2 + (axis == .vertical ? 1 - fraction : fraction) * (length - knob)
    }

    /// Value under `point`, snapped to `resolution`.
    private func value(at point: CGFloat, length: CGFloat, knob: CGFloat) -> Float {
        var fraction = (point - knob / 2) / max(1, length - knob)
        if axis == .vertical { fraction = 1 - fraction }
        let raw = range.lowerBound + Float(min(max(fraction, 0), 1)) * (range.upperBound - range.lowerBound)
        return (raw / resolution).rounded() * resolution
    }
}
