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
    }

    private func band(label: String, value: Float, range: ClosedRange<Float>, set: @escaping (Float) -> Void) -> some View {
        VStack(spacing: 6) {
            Text(Self.decibels(value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44)
            VerticalSlider(value: value, range: range, onChange: set)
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
            Slider(value: Binding(get: { Double(player.balance) }, set: { set(Float($0)) }), in: -1...1)
                .controlSize(.small)
                .simultaneousGesture(TapGesture(count: 2).onEnded { player.setBalance(0) })
                .accessibilityLabel("Balance")
                .accessibilityValue(Self.description(player.balance))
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

/// A vertical slider for equalizer bands: drag to set, double-click to reset to 0 dB, arrow keys and
/// VoiceOver adjust in 1 dB steps. The fill runs from 0 dB to the value.
private struct VerticalSlider: View {
    let value: Float
    let range: ClosedRange<Float>
    let onChange: (Float) -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let knob: CGFloat = 14
            let y = position(of: value, height: height, knob: knob)
            let zeroY = position(of: 0, height: height, knob: knob)
            ZStack(alignment: .top) {
                Capsule()
                    .fill(.quaternary)
                    .frame(width: 4)
                    .frame(maxHeight: .infinity)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: abs(zeroY - y))
                    .offset(y: min(y, zeroY))
                Circle()
                    .fill(.background)
                    .overlay(Circle().strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(y: y - knob / 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in onChange(self.value(at: drag.location.y, height: height, knob: knob)) }
            )
            .onTapGesture(count: 2) { onChange(0) }
        }
        .accessibilityElement()
        .accessibilityValue(EqualizerView.decibels(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(range.upperBound, (value + 1).rounded()))
            case .decrement: onChange(max(range.lowerBound, (value - 1).rounded()))
            @unknown default: break
            }
        }
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .up: onChange(min(range.upperBound, (value + 1).rounded()))
            case .down: onChange(max(range.lowerBound, (value - 1).rounded()))
            default: break
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
    }

    /// Top of the track is the maximum.
    private func position(of value: Float, height: CGFloat, knob: CGFloat) -> CGFloat {
        let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
        return knob / 2 + (1 - fraction) * (height - knob)
    }

    /// Value under `y`, snapped to 0.5 dB.
    private func value(at y: CGFloat, height: CGFloat, knob: CGFloat) -> Float {
        let fraction = 1 - (y - knob / 2) / max(1, height - knob)
        let raw = range.lowerBound + Float(min(max(fraction, 0), 1)) * (range.upperBound - range.lowerBound)
        return (raw * 2).rounded() / 2
    }
}
