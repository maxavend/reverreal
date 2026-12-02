import SwiftUI

struct GenerationArtwork<Actions: View>: View {
    let ratio: CGFloat
    let maximumEdge: CGFloat
    let url: URL?
    let prompt: String
    let startedAt: Date
    let finishedAt: Date?
    let showsStillPreview: Bool
    let job: StudioModel.ActiveGeneration?
    let open: () -> Void
    let actions: Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @State private var revealed: Bool
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var isVisible = false
    @State private var colors = ParticleColors()
    @State private var finishBegan: Date?
    @State private var focused = false
    @State private var sampling = SamplingRamp()
    @State private var finalWash: CGImage?

    private var usesWatercolor: Bool { !showsStillPreview && WatercolorPreview.available }

    init(ratio: CGFloat, maximumEdge: CGFloat, url: URL?, prompt: String, startedAt: Date, finishedAt: Date?,
         showsStillPreview: Bool, job: StudioModel.ActiveGeneration?, open: @escaping () -> Void,
         @ViewBuilder actions: () -> Actions) {
        self.ratio = ratio
        self.maximumEdge = maximumEdge
        self.url = url
        self.prompt = prompt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.showsStillPreview = showsStillPreview
        self.job = job
        self.open = open
        self.actions = actions()
        _revealed = State(initialValue: url != nil)
    }

    private var revealDuration: Double {
        if usesWatercolor { return WatercolorSurface.revealDuration }
        return ParticleField.revealDuration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.spacing) {
            Color.clear
                .aspectRatio(ratio, contentMode: .fit)
                .overlay {
                    if let url {
                        Button(action: open) {
                            // Decode only the pixels the frame can show. An enlarged result can reach
                            // 8192 px (256 MB decoded), and the reveal uploads it as a Metal texture.
                            StoredImage(url: url, maxPixel: Int((maximumEdge * displayScale).rounded(.up)),
                                        label: nil, onLoadFinished: reveal)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(.rect)
                        }
                        .buttonStyle(StudioItemButton(corner: StudioMetrics.corner))
                        .blur(radius: revealed || focused ? 0 : 4.5)
                        .clipShape(.rect(cornerRadius: StudioMetrics.corner))
                        .mask {
                            if revealed {
                                Rectangle()
                            } else {
                                Ellipse()
                                    .scaleEffect(focused ? 1.7 : 0.35)
                                    .blur(radius: 12)
                            }
                        }
                        .opacity(revealed || (focused && !usesWatercolor) ? 1 : 0)
                        .disabled(!loaded || !revealed)
                        .allowsHitTesting(loaded && revealed)
                        .accessibilityHidden(!loaded || !revealed)
                        .accessibilityLabel("Abrir imagen generada")
                        .accessibilityHint(String(prompt.prefix(140)))
                    }
                    if !revealed {
                        workingArtwork
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: min(maximumEdge, maximumEdge * ratio))
            if url != nil && ((revealed && loaded) || loadFailed) {
                completedFooter
            } else {
                if usesWatercolor || showsStillPreview { inlineStatus } else { status }
            }
        }
        .frame(maxWidth: min(maximumEdge, max(280, maximumEdge * ratio)), alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onScrollVisibilityChange(threshold: 0.05) { isVisible = $0 }
        .onChange(of: job?.preview, initial: true) { _, frame in
            guard !showsStillPreview, !usesWatercolor, let frame else { return }
            colors.transition(to: frame, at: .now)
        }
        .onChange(of: job?.progress, initial: true) { _, fraction in
            guard !showsStillPreview, !usesWatercolor, let fraction, fraction.isFinite else { return }
            sampling = sampling.advancing(to: min(1, max(0, fraction)), at: .now)
        }
        .onChange(of: animate) { _, active in
            if !active, finishBegan != nil { finishReveal() }
        }
        .task(id: finishBegan) {
            guard finishBegan != nil else { return }
            withAnimation(.easeInOut(duration: revealDuration)) { focused = true }
            do {
                try await Task.sleep(for: .seconds(revealDuration))
                finishReveal()
            } catch { /* The view disappeared or motion was disabled. */ }
        }
    }

    private var animate: Bool { !showsStillPreview && !reduceMotion && isVisible && scenePhase == .active }

    @ViewBuilder private var workingArtwork: some View {
        if showsStillPreview {
            RoundedRectangle(cornerRadius: StudioMetrics.corner)
                .fill(StudioPalette.surface)
                .overlay {
                    if let preview = job?.preview {
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .scaledToFit()
                            .opacity(0.72)
                    }
                }
                .clipShape(.rect(cornerRadius: StudioMetrics.corner))
        } else if usesWatercolor {
            WatercolorPreview(preview: job?.preview, final: finalWash, progress: job?.progress, startedAt: startedAt,
                              finishBegan: finishBegan, animates: animate, reduceMotion: reduceMotion)
                .clipShape(.rect(cornerRadius: StudioMetrics.corner))
        } else { particles }
    }

    private var particles: some View {
        ParticleField(sampling: sampling, startedAt: startedAt, colors: colors, finishBegan: finishBegan,
                      animates: animate, reduceMotion: reduceMotion)
    }

    private var statusLabel: String {
        loadFailed ? "Imagen no disponible" : loaded ? (revealed ? "Imagen lista" : "Revelando la imagen") : job?.label ?? "Abriendo la imagen"
    }

    private var completedFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                completionSummary
                Spacer(minLength: 0)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                completionSummary
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                completionSummary
                actions.labelStyle(.iconOnly)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var completionSummary: some View {
        HStack(spacing: 5) {
            Image(systemName: loadFailed ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(StudioPalette.accent)
            Text(statusLabel)
                .fontWeight(.medium)
                .foregroundStyle(StudioPalette.ink)
            if let finishedAt {
                let seconds = max(0, Int(finishedAt.timeIntervalSince(startedAt)))
                Text("·")
                Text(seconds < 60 ? "\(seconds) s" : String(format: "%d:%02d min", seconds / 60, seconds % 60))
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(StudioPalette.mutedInk)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statusLabel)
        .accessibilityValue(accessibleProgress)
        .accessibilityIdentifier("generationStatus")
    }

    private var inlineStatus: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            TimelineView(.periodic(from: startedAt, by: 1)) { tick in
                let seconds = max(0, Int((finishedAt ?? tick.date).timeIntervalSince(startedAt)))
                Text(seconds < 60 ? "\(seconds) s" : String(format: "%d:%02d min", seconds / 60, seconds % 60))
            }
            .foregroundStyle(StudioPalette.mutedInk)
            Spacer(minLength: 4)
            Text(statusLabel)
                .accessibilityValue(accessibleProgress)
                .accessibilityIdentifier("generationStatus")
                .multilineTextAlignment(.trailing)
            if let progress = job?.progress, progress.isFinite, !revealed {
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(StudioPalette.accent)
                    .fontWeight(.semibold)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(StudioPalette.ink)
        .frame(maxWidth: min(maximumEdge, maximumEdge * ratio))
    }

    private var status: some View {
        let label = statusLabel
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            GenerationStatusText(label: label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(StudioPalette.ink)
                .lineLimit(2)
            if let fraction = job?.progress, fraction.isFinite, !revealed {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .fontWeight(.semibold)
                    .foregroundStyle(StudioPalette.accent)
                    .fixedSize()
            }
            Spacer(minLength: 8)
            if finishedAt != nil || url == nil {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                    if let finishedAt {
                        Text(Duration.seconds(max(0, finishedAt.timeIntervalSince(startedAt))),
                             format: .units(allowed: [.minutes, .seconds], width: .abbreviated))
                    } else {
                        Text(startedAt, style: .timer)
                    }
                }
                .fixedSize()
                .help(finishedAt == nil ? "Tiempo transcurrido" : "Tiempo total")
            }
        }
        .frame(maxWidth: min(264, max(200, maximumEdge * min(1, ratio))), alignment: .leading)
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(StudioPalette.mutedInk)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(accessibleProgress)
        .accessibilityIdentifier("generationStatus")
    }

    private var accessibleProgress: Text {
        if let finishedAt {
            let duration = Duration.seconds(max(0, finishedAt.timeIntervalSince(startedAt)))
            return Text("Tiempo total \(duration, format: .units(allowed: [.minutes, .seconds], width: .wide))")
        }
        if let fraction = job?.progress {
            return Text("\(fraction, format: .percent.precision(.fractionLength(0))). Tiempo transcurrido \(startedAt, style: .timer)")
        }
        return url == nil ? Text("Tiempo transcurrido \(startedAt, style: .timer)") : Text("")
    }

    private func reveal(_ image: CGImage?) {
        loaded = image != nil
        loadFailed = image == nil
        guard !revealed else { return }
        guard let image, animate else { finishReveal(); return }
        let now = Date.now
        if usesWatercolor { finalWash = image }
        if !usesWatercolor && colors.current.isEmpty { colors.transition(to: image, at: now) }
        finishBegan = now
    }

    private func finishReveal() {
        revealed = true
        focused = true
        finishBegan = nil
        colors = ParticleColors()
        finalWash = nil
    }

}

private func eased(_ value: Double, from start: Double, to end: Double) -> Double {
    let t = min(1, max(0, (value - start) / (end - start)))
    return t * t * (3 - 2 * t)
}

// Blend real sampling events on the particle clock, without a second display-link animation.
private struct SamplingRamp {
    static let duration = 0.90
    var source = 0.0
    var target = 0.0
    var changedAt = Date.now

    func value(at date: Date) -> Double {
        source + (target - source) * eased(date.timeIntervalSince(changedAt), from: 0, to: Self.duration)
    }

    func advancing(to fraction: Double, at date: Date) -> Self {
        Self(source: value(at: date), target: fraction, changedAt: date)
    }
}

// One small color sample per particle. Only rebuilt when the helper publishes a new frame.
private struct ParticlePalette {
    static let side = 52
    let bytes: [UInt8]

    init?(_ image: CGImage) {
        let side = Self.side
        let stride = side * 4
        var bytes = [UInt8](repeating: 0, count: stride * side)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: stride, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                              CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }
}

// Preview frames only contribute colors. Never enlarge a preview bitmap into the artwork.
private struct ParticleColors {
    private(set) var previous: [UInt8] = []
    private(set) var current: [UInt8] = []
    private var changedAt = Date.distantPast

    func blend(at date: Date) -> Double {
        eased(date.timeIntervalSince(changedAt), from: 0, to: 0.70)
    }

    mutating func transition(to image: CGImage, at date: Date) {
        guard let next = ParticlePalette(image) else { return }
        let amount = blend(at: date)
        if !previous.isEmpty && amount < 1 {
            previous = zip(previous, current).map { old, new in
                UInt8((Double(old) + (Double(new) - Double(old)) * amount).rounded())
            }
        } else {
            previous = current
        }
        current = next.bytes
        changedAt = date
    }
}

private struct Particle {
    let target: CGPoint
    let cloud: CGPoint
    let flowA: CGPoint
    let flowB: CGPoint
    let phaseX: Double
    let phaseY: Double
    let delay: Double
    let assemblyStart: Double
    let radius: Double
    let gray: Double

    // Seeded once, so adjacent previews share the same points and never flicker.
    static let field: [Particle] = {
        var state: UInt32 = 0xb70e4b03
        func unit() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / 16_777_216
        }
        let side = ParticlePalette.side
        return (0..<(side * side)).map { index in
            let target = CGPoint(x: (Double(index % side) + unit()) / Double(side),
                                 y: (Double(index / side) + unit()) / Double(side))
            // Layer the samples so the drifting cloud thins out before the canvas edges.
            let cloud = CGPoint(x: 0.05 + 0.44 * unit() + 0.29 * unit() + 0.17 * unit(),
                                y: 0.05 + 0.48 * unit() + 0.27 * unit() + 0.15 * unit())
            let angle = unit() * 2 * .pi
            // Nearby particles share a phase in each current; crossing currents bend their paths.
            let a = 3.4 * target.x + 4.1 * target.y
            let b = 4.8 * target.x - 2.7 * target.y
            let dx = 2 * abs(target.x - 0.5)
            let dy = 2 * abs(target.y - 0.5)
            // Nearby points settle in loose waves. The outer contours arrive last.
            let assemblyStart = 0.05 + 0.58 * hypot(dx, dy) + 0.15 * eased(max(dx, dy), from: 0.72, to: 1)
                              + 0.06 * sin(2 * a) * cos(b) + 0.08 * unit()
            return Particle(target: target, cloud: cloud,
                            flowA: CGPoint(x: cos(a), y: sin(a)), flowB: CGPoint(x: cos(b), y: sin(b)),
                            phaseX: cos(angle), phaseY: sin(angle),
                            delay: unit(), assemblyStart: assemblyStart,
                            radius: 0.54 + 0.85 * unit(), gray: 0.20 + 0.77 * unit())
        }
    }()
}

private struct ParticleField: View {
    static let revealDuration = 1.85
    // Let the outermost dots keep their full silhouette as they reach the image boundary.
    private static let drawingInset: CGFloat = 16
    @Environment(\.colorScheme) private var colorScheme

    let sampling: SamplingRamp
    let startedAt: Date
    let colors: ParticleColors
    let finishBegan: Date?
    let animates: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animates)) { tick in
            let date = tick.date
            let phase = finishBegan.map {
                min(1, max(0, date.timeIntervalSince($0) / Self.revealDuration))
            } ?? 0
            Canvas(rendersAsynchronously: true) { graphics, size in
                let elapsed = reduceMotion ? 4 : max(0, date.timeIntervalSince(startedAt))
                let progress = animates ? sampling.value(at: date) : sampling.target
                graphics.withCGContext { context in
                    let imageBounds = CGRect(origin: .zero, size: size).insetBy(dx: Self.drawingInset, dy: Self.drawingInset)
                    context.translateBy(x: imageBounds.minX, y: imageBounds.minY)
                    draw(in: context, size: imageBounds.size, elapsed: elapsed, progress: progress,
                         finish: eased(phase, from: 0, to: 1), paletteBlend: animates ? colors.blend(at: date) : 1)
                }
            }
            .padding(-Self.drawingInset)
            // Dissolve the whole field in one pass. Overlapping circles retain their
            // sharp edges without accumulating opacity or painting patches over the photo.
            .opacity(1 - eased(phase, from: 0, to: 0.80))
        }
    }

    private func draw(in context: CGContext, size: CGSize, elapsed: TimeInterval,
                      progress: Double, finish: Double, paletteBlend: Double) {
        let hasColor = !colors.current.isEmpty
        let presence = colors.previous.isEmpty ? paletteBlend : 1
        let approach = hasColor ? presence * 0.32 * eased(progress, from: 0.24, to: 1) : 0
        let color = presence * (0.24 + 0.76 * eased(max(progress, finish), from: 0.30, to: 0.56))
        let cellWidth = size.width / Double(ParticlePalette.side)
        let cellHeight = size.height / Double(ParticlePalette.side)
        let cellDiagonal = hypot(cellWidth, cellHeight)
        let wave = sin(elapsed * 0.64)
        let swell = cos(elapsed * 0.64)
        let crossWave = sin(elapsed * 0.89)
        let crossSwell = cos(elapsed * 0.89)
        let pointScale = max(0.58, min(size.width, size.height) / 390)
        let drift = reduceMotion ? 0 : 1.0
        // Give sparse points contrast against the current surface. As they fill the frame,
        // return to the sampled colors. The full-resolution photo always uses its own colors.
        let dark = colorScheme == .dark
        let sparse = 1 - eased(progress, from: 0.44, to: 1)
        let contrast = (dark ? 0.28 : 0.40) * sparse
        let colorScale = color * (1 - contrast) / 255
        let colorOffset = dark ? color * contrast : 0
        for (index, particle) in Particle.field.enumerated() {
            let onset = particle.delay * 0.65
            if elapsed < onset { continue }
            let visibility = eased(elapsed, from: onset, to: onset + 0.45)
            let expansion = eased(elapsed, from: onset, to: 1.8 + onset)
            let settled = hasColor ? presence * eased(progress, from: particle.assemblyStart,
                                                      to: particle.assemblyStart + 0.30) : 0
            let gathered = approach + (1 - approach) * settled
            let assembly = gathered + (1 - gathered) * finish
            let currentX = 0.68 * (wave * particle.flowA.x + swell * particle.flowA.y)
                         + 0.32 * (crossSwell * particle.flowB.x - crossWave * particle.flowB.y)
            let currentY = 0.68 * (swell * particle.flowA.x - wave * particle.flowA.y)
                         + 0.32 * (crossWave * particle.flowB.x + crossSwell * particle.flowB.y)
            let eddyX = particle.phaseX * wave + particle.phaseY * swell
            let eddyY = particle.phaseX * swell - particle.phaseY * wave
            let flowX = drift * expansion * (0.80 * currentX + 0.20 * eddyX)
            let flowY = drift * expansion * (0.80 * currentY + 0.20 * eddyY)
            let spread = 0.28 + 0.72 * expansion
            let airborneX = 0.5 + (particle.cloud.x - 0.5) * spread
            let airborneY = 0.5 + (particle.cloud.y - 0.5) * spread
            // Movement gradually narrows to the size of a cell as the image takes shape.
            let x = (airborneX + assembly * (particle.target.x - airborneX)) * size.width
                  + flowX * ((1 - assembly) * size.width * 0.038 + cellWidth * 0.55)
            let y = (airborneY + assembly * (particle.target.y - airborneY)) * size.height
                  + flowY * ((1 - assembly) * size.height * 0.038 + cellHeight * 0.55)
            let seedRadius = particle.radius * pointScale * (0.72 + 0.28 * expansion)
            let bloom = eased(settled, from: 0.65, to: 1)
            let radius = seedRadius + (bloom * (0.22 + 0.06 * particle.delay) + finish * 0.35) * cellDiagonal
            let gray = dark ? 0.15 + 0.85 * particle.gray : 0.74 - 0.65 * particle.gray
            if hasColor {
                let offset = 4 * index
                let base = gray * (1 - color) + colorOffset
                func channel(_ i: Int) -> Double {
                    let next = Double(colors.current[i])
                    guard paletteBlend < 1, !colors.previous.isEmpty else { return base + next * colorScale }
                    let old = Double(colors.previous[i])
                    return base + (old + (next - old) * paletteBlend) * colorScale
                }
                context.setFillColor(red: channel(offset), green: channel(offset + 1), blue: channel(offset + 2), alpha: visibility)
            } else {
                context.setFillColor(gray: gray, alpha: visibility)
            }
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
    }
}
