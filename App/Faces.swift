import MetalKit
import SwiftUI

/// What is inside the ring, picked on page 2.
enum DialFace: String, CaseIterable {
    case sky, endurance, liquid, tunnel, aurora, planet, hole, road, bars

    var name: String {
        switch self {
        case .sky: return "Night sky"
        case .endurance: return "Endurance"
        case .liquid: return "Liquid"
        case .tunnel: return "Star tunnel"
        case .aurora: return "Northern lights"
        case .planet: return "Planet"
        case .hole: return "Black hole"
        case .road: return "Neon road"
        case .bars: return "Light bars"
        }
    }

    /// The ring colours that go with the picture, top first; nil where the plain blue fits.
    var ring: [Color]? {
        switch self {
        case .liquid: return [Color(red: 0.12, green: 0.55, blue: 1), Color(red: 0.49, green: 0.94, blue: 1)]
        case .tunnel: return [Color(red: 0.23, green: 0.42, blue: 1), Color(red: 0.69, green: 0.49, blue: 1)]
        case .aurora: return [Color(red: 0.07, green: 0.79, blue: 0.54), Color(red: 0.48, green: 1, blue: 0.72)]
        case .planet: return [Color(red: 0.12, green: 0.4, blue: 1), Color(red: 0.54, green: 0.83, blue: 1)]
        case .hole: return [Color(red: 0.35, green: 0.36, blue: 1), Color(red: 0.81, green: 0.88, blue: 1)]
        case .road: return [Color(red: 1, green: 0.18, blue: 0.66), Color(red: 0.36, green: 0.89, blue: 1)]
        case .bars: return [Color(red: 0.12, green: 0.4, blue: 1), Color(red: 0.42, green: 0.86, blue: 1)]
        case .sky, .endurance: return nil
        }
    }

    /// The number Faces.metal knows the picture by; nil for the faces SwiftUI draws itself.
    var picture: Int32? {
        switch self {
        case .liquid: return 0
        case .tunnel: return 1
        case .aurora: return 2
        case .planet: return 3
        case .hole: return 4
        case .road: return 5
        case .sky, .endurance, .bars: return nil
        }
    }
}

/// One of the moving pictures inside the dial, drawn by the graphics chip with the recipe in Faces.metal.
struct MovingFace: UIViewRepresentable {
    let picture: Int32
    let kmh: Double
    let push: Double

    func makeCoordinator() -> Painter { Painter() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        context.coordinator.prepare(view)
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.picture = picture
        context.coordinator.kmh = Float(kmh)
        context.coordinator.push = Float(push)
    }

    final class Painter: NSObject, MTKViewDelegate {
        var picture: Int32 = 0
        var kmh: Float = 0
        var push: Float = 0
        private var pipeline: MTLRenderPipelineState?
        private var queue: MTLCommandQueue?
        private var time: Float = 0, travel: Float = 0, speed: Float = 0, lean: Float = 0
        private var last: CFTimeInterval?

        /// Must match "Uniforms" in Faces.metal, field for field.
        struct Uniforms {
            var size: SIMD2<Float>
            var time, travel, speed, push: Float
            var picture: Int32
        }

        func prepare(_ view: MTKView) {
            guard let device = view.device, let library = device.makeDefaultLibrary() else { return }
            let recipe = MTLRenderPipelineDescriptor()
            recipe.vertexFunction = library.makeFunction(name: "faceVertex")
            recipe.fragmentFunction = library.makeFunction(name: "faceFragment")
            recipe.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pipeline = try? device.makeRenderPipelineState(descriptor: recipe)
            queue = device.makeCommandQueue()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipeline, let queue, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            let now = CACurrentMediaTime()
            let step = Float(min(0.1, last.map { now - $0 } ?? 0))
            last = now
            // GPS sends one speed a second; glide towards it, so the picture never jumps.
            speed += (kmh - speed) * min(1, step * 2)
            lean += (push - lean) * min(1, step * 5)
            time += step
            travel += speed / 40 * step
            var numbers = Uniforms(size: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                                   time: time, travel: travel, speed: speed, push: lean, picture: picture)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&numbers, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commands.present(drawable)
            commands.commit()
        }
    }
}

/// A ring of bars that light up with the speed and dance a little, blue through green to pink. Stands still at a standstill.
struct LightBars: View {
    let kmh: Double
    private static let count = 72

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: kmh == 0)) { tick in
            Canvas { context, size in
                let r = min(size.width, size.height) / 2
                let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                let t = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)),
                             with: .radialGradient(Gradient(colors: [Color(red: 0.043, green: 0.075, blue: 0.19), Color(red: 0.016, green: 0.024, blue: 0.06)]), center: mid, startRadius: 0, endRadius: r))
                func bars(in layer: inout GraphicsContext, lit: Bool) {
                    for i in 0..<Self.count {
                        let share = Double(i) / Double(Self.count)
                        guard (share * 70 <= kmh) == lit else { continue }
                        let wave = 0.5 + 0.5 * sin(t * 5 + Double(i) * 0.9) * sin(t * 3.1 + Double(i) * 0.37)
                        let length = r * (lit ? 0.1 + 0.15 * wave * (0.35 + kmh / 70) : 0.05)
                        let hue = 212 - share * 133        // blue at the bottom, over cyan to green …
                        let colour = lit ? Color(hue: (hue < 100 ? hue + 230 : hue) / 360, saturation: 0.76, brightness: 1) : Color(red: 0.11, green: 0.14, blue: 0.25)     // … and pink at the top end
                        var bar = layer
                        bar.translateBy(x: mid.x, y: mid.y)
                        bar.rotate(by: .degrees(90 + share * 360))
                        bar.stroke(Path { $0.move(to: CGPoint(x: r * 0.95, y: 0)); $0.addLine(to: CGPoint(x: r * 0.95 - length, y: 0)) },
                                   with: .color(colour), style: StrokeStyle(lineWidth: r * 0.034, lineCap: .round))
                    }
                }
                bars(in: &context, lit: false)
                context.drawLayer { glow in          // the lit bars once blurred as their glow, then sharp on top
                    glow.addFilter(.blur(radius: r * 0.05))
                    bars(in: &glow, lit: true)
                }
                bars(in: &context, lit: true)
            }
        }
    }
}
