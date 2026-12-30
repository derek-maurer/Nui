import MetalKit
import SwiftUI

// Ported from OpenCode Mobile (`DotScopeView.swift`, `DotScopeBeamField.swift`,
// `DotScopeSimulation.swift`, `DotScopeShaders.metal`), MIT License.
// Copyright (c) 2026 Anomaly. See `NOTICE.md` in this folder.

/// Shared gain curve for the dot-matrix scope: low RMS/dB meter values get a
/// square-root lift so ordinary speech moves the traces strongly.
private func amplifiedDotScopeLevel(_ raw: Float) -> Float {
    min(1, max(0, sqrt(max(0, raw)) * 1.35))
}

/// The dictation bar's visual: an LED dot-matrix oscilloscope where your voice
/// is a warm pearl trace, with phosphor trails and a soft glow behind the
/// recording button. Under Reduce Motion it is the quiet state, still.
struct DictationScopeView: View {
    /// Room at each end for the bar's controls; the traces fade out there.
    var leadingInset: Float = 50
    var trailingInset: Float = 50
    /// Optional per-trace levels for voice mode. When nil, the dictation
    /// microphone meter drives both traces.
    var youLevel: Float? = nil
    var agentLevel: Float? = nil
    /// Voice mode uses the warm trace for the user and the cool pearl trace for
    /// the assistant; dictation draws both traces in the warm palette.
    var useAgentPalette: Bool = false
    /// Overrides the scene-phase pause for panels hosted outside a SwiftUI
    /// scene (the push-to-talk overlay animates while Nui is inactive).
    var isPausedOverride: Bool? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if DotScopeRenderer.isSupported {
            DotScopeRepresentable(
                insets: SIMD2(leadingInset, trailingInset),
                isStill: reduceMotion,
                isPaused: isPausedOverride ?? (scenePhase != .active),
                isDark: colorScheme == .dark,
                youLevel: youLevel,
                agentLevel: agentLevel,
                useAgentPalette: useAgentPalette
            )
        } else {
            DotScopeFallback()
        }
    }
}

/// Shared Metal setup and triple-buffered field ring for the dot-matrix scope.
struct DotScopeMetalShared: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    /// Shared device, command queue, and default shader library.
    private static let context: (device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary)? = {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary()
        else { return nil }
        return (device, queue, library)
    }()

    static func make(fragment: String) -> Self? {
        guard let context else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = context.library.makeFunction(name: "dotScopeVertex")
        descriptor.fragmentFunction = context.library.makeFunction(name: fragment)
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? context.device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        return Self(device: context.device, queue: context.queue, pipeline: pipeline)
    }

    /// A compute kernel from the shared library, on the shared device.
    static func makeCompute(kernel: String) -> (device: MTLDevice, pipeline: MTLComputePipelineState)? {
        guard let context, let function = context.library.makeFunction(name: kernel),
              let pipeline = try? context.device.makeComputePipelineState(function: function)
        else { return nil }
        return (context.device, pipeline)
    }

    @MainActor
    func encodeTriangle<Uniforms: BitwiseCopyable>(
        in view: MTKView,
        commands: any MTLCommandBuffer,
        uniforms: Uniforms,
        buffer: (any MTLBuffer)? = nil
    ) {
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else {
            commands.commit()
            return
        }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        if let buffer {
            encoder.setFragmentBuffer(buffer, offset: 0, index: 1)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    /// The pearl palette: warm for you, cool for the agent; cores are where a
    /// trace burns brightest. In dictation mode both traces use the warm one.
    static func pearlPalette(dark: Bool) -> (you: SIMD4<Float>, youCore: SIMD4<Float>, agent: SIMD4<Float>, agentCore: SIMD4<Float>) {
        dark
            ? (
                [0.86, 0.83, 0.77, 1],
                [0.98, 0.96, 0.92, 1],
                [0.70, 0.75, 0.84, 1],
                [0.92, 0.95, 1.0, 1]
            )
            : (
                [0.62, 0.53, 0.40, 1],
                [0.47, 0.38, 0.26, 1],
                [0.40, 0.47, 0.58, 1],
                [0.24, 0.31, 0.43, 1]
            )
    }
}

/// Steps the scope's simulation at a fixed rate and draws the lit grid.
final class DotScopeRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms {
        var grid: SIMD4<Float>
        var origin: SIMD4<Float>
        var state: SIMD4<Float>
        var window: SIMD4<Float>
        var glow: SIMD4<Float>
        var you: SIMD4<Float>, youCore: SIMD4<Float>, agent: SIMD4<Float>, agentCore: SIMD4<Float>
        var bar: SIMD4<Float>
        var shape: SIMD4<Float>
    }

    var device: MTLDevice { field.shared.device }
    private let field: DotScopeBeamField

    private var simulation = DotScopeSimulation()
    private var lastFrame: CFTimeInterval?

    /// The microphone meter the trace follows.
    var levels = DictationLevels.shared
    /// Room at each end for the bar's controls.
    var insets: SIMD2<Float> = [DotScopeSimulation.windowInset, DotScopeSimulation.windowInset]
    var isDark = true
    var isStill = false
    /// Voice mode levels override the dictation microphone meter.
    var youLevelOverride: Float?
    var agentLevelOverride: Float?
    var useAgentPalette = false

    /// The device, queue and compiled pipeline every scope shares. Building
    /// them compiles the shaders, so `prewarm()` does it before the first
    /// dictation bar appears.
    private static let shared = DotScopeMetalShared.make(fragment: "dotScopeFragment")
    private static let beamPipeline = DotScopeMetalShared.makeCompute(kernel: "dotScopeBeam")?.pipeline
    nonisolated(unsafe) private static var prepared = false

    static var isSupported: Bool { shared != nil && beamPipeline != nil }

    /// Builds the shared pipelines off the main thread.
    static func prewarm() {
        guard !prepared else { return }
        prepared = true
        Task.detached(priority: .userInitiated) {
            _ = shared
            _ = beamPipeline
        }
    }

    static func make() -> DotScopeRenderer? {
        guard let shared, let beamPipeline else { return nil }
        return DotScopeRenderer(shared, pipeline: beamPipeline)
    }

    private init(_ shared: DotScopeMetalShared, pipeline: MTLComputePipelineState) {
        self.field = DotScopeBeamField(shared, pipeline: pipeline)
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if isStill {
            MainActor.assumeIsolated { redraw(view) }
        }
    }

    /// After a pause the scope resumes where it was instead of fast-forwarding.
    func resetClock() {
        lastFrame = nil
    }

    func draw(in view: MTKView) {
        MainActor.assumeIsolated {
            drawMain(in: view)
        }
    }

    @MainActor
    private func drawMain(in view: MTKView) {
        guard let grid = field.prepareGrid(in: view) else { return }

        if isStill {
            simulation = .still(connected: true)
            simulation.windowInsets = insets
            easedInsets = insets
        } else {
            let now = CACurrentMediaTime()
            let elapsed = min(0.1, now - (lastFrame ?? now))
            lastFrame = now
            let target = insets
            let eased = easedInsets.map { $0 + (target - $0) * min(1, Float(elapsed) * 12) } ?? target
            easedInsets = eased
            simulation.windowInsets = eased
            let meterLevel = levels.level
            let you: Float
            let agent: Float
            if youLevelOverride != nil || agentLevelOverride != nil {
                you = youLevelOverride ?? meterLevel
                agent = agentLevelOverride ?? (meterLevel * 0.85)
            } else {
                // Dictation: lift the dB meter the same way voice mode does so
                // normal speech visibly drives the dotted traces.
                you = amplifiedDotScopeLevel(meterLevel)
                agent = amplifiedDotScopeLevel(meterLevel * 0.85)
            }
            simulation.advance(by: elapsed, you: you, agent: agent, connected: true)
        }

        field.draw(in: view, grid: grid, beams: simulation.takeBeams(grid: grid), uniforms: uniforms(grid: grid))
    }

    private var easedInsets: SIMD2<Float>?

    private func uniforms(grid: DotScopeGrid) -> Uniforms {
        let palette = DotScopeMetalShared.pearlPalette(dark: isDark)
        let eased = easedInsets ?? insets
        return Uniforms(
            grid: [grid.pitch, Float(grid.columns), Float(grid.rows), grid.scale],
            origin: [grid.originX, grid.originY, grid.width, grid.height],
            state: [simulation.live, isDark ? 1 : 0, 1, 1],
            window: [eased.x, 24, eased.y, 0],
            glow: [simulation.glow.x, simulation.glow.y, simulation.breath, simulation.live],
            you: palette.you,
            youCore: palette.youCore,
            agent: useAgentPalette ? palette.agent : palette.you,
            agentCore: useAgentPalette ? palette.agentCore : palette.youCore,
            bar: [0, grid.width, 0, 0],
            shape: [grid.height / 2, 0, 0, 0]
        )
    }

    @MainActor
    private func redraw(_ view: MTKView) {
        #if os(macOS)
        view.needsDisplay = true
        #else
        view.setNeedsDisplay()
        #endif
    }
}

// MARK: - Platform view

#if os(iOS)
struct DotScopeRepresentable: UIViewRepresentable {
    var insets: SIMD2<Float>
    var isStill: Bool
    var isPaused: Bool
    var isDark: Bool
    var youLevel: Float?
    var agentLevel: Float?
    var useAgentPalette: Bool

    final class Coordinator {
        let renderer: DotScopeRenderer?

        init() {
            renderer = DotScopeRenderer.make()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        makeView(renderer: context.coordinator.renderer)
    }

    func updateUIView(_ view: MTKView, context: Context) {
        update(view, renderer: context.coordinator.renderer)
    }

    static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.delegate = nil
        view.isPaused = true
    }
}
#else
struct DotScopeRepresentable: NSViewRepresentable {
    var insets: SIMD2<Float>
    var isStill: Bool
    var isPaused: Bool
    var isDark: Bool
    var youLevel: Float?
    var agentLevel: Float?
    var useAgentPalette: Bool

    final class Coordinator {
        let renderer: DotScopeRenderer?

        init() {
            renderer = DotScopeRenderer.make()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        makeView(renderer: context.coordinator.renderer)
    }

    func updateNSView(_ view: MTKView, context: Context) {
        update(view, renderer: context.coordinator.renderer)
    }

    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        view.delegate = nil
        view.isPaused = true
    }
}
#endif

private extension DotScopeRepresentable {
    func makeView(renderer: DotScopeRenderer?) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer?.device)
        view.isPaused = true
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .clear
        #else
        view.wantsLayer = true
        view.layer?.isOpaque = false
        #endif
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.delegate = renderer
        #if os(iOS)
        view.isUserInteractionEnabled = false
        #endif
        update(view, renderer: renderer)
        return view
    }

    func update(_ view: MTKView, renderer: DotScopeRenderer?) {
        guard let renderer else { return }
        renderer.insets = insets
        renderer.isDark = isDark
        renderer.isStill = isStill
        renderer.youLevelOverride = youLevel
        renderer.agentLevelOverride = agentLevel
        renderer.useAgentPalette = useAgentPalette

        if isStill {
            renderer.resetClock()
            view.preferredFramesPerSecond = 1
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            #if os(macOS)
            view.needsDisplay = true
            #else
            view.setNeedsDisplay()
            #endif
        } else if isPaused {
            renderer.resetClock()
            view.isPaused = true
            view.enableSetNeedsDisplay = true
        } else {
            view.preferredFramesPerSecond = 60
            view.isPaused = false
            view.enableSetNeedsDisplay = false
        }
    }
}

/// Clips the dot-matrix scope to the open span between the bar's controls so
/// no dots or glow can draw underneath the buttons. The shader also fades the
/// traces inside this window; the mask makes that boundary physical.
struct DotScopeControlsMask: View {
    let leadingClear: CGFloat
    let trailingClear: CGFloat

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: max(0, leadingClear))
                Color.black
                Color.clear
                    .frame(width: max(0, trailingClear))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Fallback

/// A small Canvas dot grid for the rare case Metal or the shader library is
/// unavailable. It follows the same warm-pearl level, without the GPU trails.
private struct DotScopeFallback: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            Canvas { context, size in
                let level = CGFloat(
                    amplifiedDotScopeLevel(DictationLevels.shared.level)
                )
                let time = timeline.date.timeIntervalSinceReferenceDate
                let pitch: CGFloat = 4
                let columns = max(1, Int(size.width / pitch))
                let rows = max(1, Int(size.height / pitch))
                let originX = (size.width - CGFloat(columns) * pitch) / 2
                let originY = (size.height - CGFloat(rows) * pitch) / 2
                let color = Color(red: 0.78, green: 0.72, blue: 0.62)
                for column in 0..<columns {
                    let x = CGFloat(column) / CGFloat(max(1, columns - 1))
                    let envelope = sin(.pi * x) * level
                    let wave = sin(x * 9 + time * 2.6) * envelope
                    let y = CGFloat(rows - 1) / 2 - wave * CGFloat(rows) * 0.35
                    for row in 0..<rows {
                        let distance = abs(CGFloat(row) - y)
                        let intensity = max(0, 1 - distance / 2.4)
                        guard intensity > 0.02 else { continue }
                        let radius = pitch * (0.18 + 0.22 * intensity)
                        let rect = CGRect(
                            x: originX + CGFloat(column) * pitch + pitch / 2 - radius,
                            y: originY + CGFloat(row) * pitch + pitch / 2 - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(Double(intensity))))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
