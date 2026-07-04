import SwiftUI
import MetalKit
import simd

/// 화면 안에서 치즈가 차지하는 영역 계산 (렌더러와 터치 처리가 공유)
struct CheeseLayout {
    let rect: CGRect

    init(viewSize: CGSize) {
        let side = min(viewSize.width, viewSize.height) * 0.74
        let center = CGPoint(x: viewSize.width / 2,
                             y: viewSize.height / 2 - viewSize.height * 0.02)
        rect = CGRect(x: center.x - side / 2, y: center.y - side / 2,
                      width: side, height: side)
    }

    /// UIKit 좌표(y 아래로 증가) → 치즈 단위 좌표(0...1, 좌하단 원점)
    func unit(from point: CGPoint) -> SIMD2<Float> {
        SIMD2(Float((point.x - rect.minX) / rect.width),
              Float((rect.maxY - point.y) / rect.height))
    }
}

struct CheeseMetalView: UIViewRepresentable {
    let simulation: CheeseSimulation

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var renderer: CheeseRenderer?
    }

    func makeUIView(context: Context) -> CheeseTouchView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal을 지원하지 않는 기기입니다")
        }
        let view = CheeseTouchView(frame: .zero, device: device)
        view.simulation = simulation
        view.preferredFramesPerSecond = 120
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isMultipleTouchEnabled = true

        let renderer = CheeseRenderer(device: device, simulation: simulation)
        context.coordinator.renderer = renderer
        view.delegate = renderer
        return view
    }

    func updateUIView(_ uiView: CheeseTouchView, context: Context) {}
}

/// 멀티터치를 시뮬레이션 grab으로 넘겨주는 MTKView
final class CheeseTouchView: MTKView {
    var simulation: CheeseSimulation?

    private func unit(for touch: UITouch) -> SIMD2<Float> {
        CheeseLayout(viewSize: bounds.size).unit(from: touch.location(in: self))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { simulation?.beginGrab(key: touch, at: unit(for: touch)) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { simulation?.moveGrab(key: touch, to: unit(for: touch)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { simulation?.endGrab(key: touch) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { simulation?.endGrab(key: touch) }
    }
}

// MARK: - Renderer

/// Xcode 26은 Metal 툴체인이 별도 설치라 .metal 파일 대신 런타임에 컴파일한다.
private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float2 position;   // NDC
    float2 uv;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut cheese_vertex(constant VertexIn *vertices [[buffer(0)]],
                               uint vid [[vertex_id]]) {
    VertexOut out;
    out.position = float4(vertices[vid].position, 0.0, 1.0);
    out.uv = vertices[vid].uv;
    return out;
}

fragment float4 cheese_fragment(VertexOut in [[stage_in]],
                                texture2d<float> tex [[texture(0)]],
                                constant float &alpha [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    return tex.sample(s, in.uv) * alpha;   // premultiplied alpha
}
"""

final class CheeseRenderer: NSObject, MTKViewDelegate {

    private struct Vertex {
        var position: SIMD2<Float>   // NDC
        var uv: SIMD2<Float>
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let simulation: CheeseSimulation

    private let cheeseTexture: MTLTexture
    private let shadowTexture: MTLTexture

    private let cheeseVertexBuffer: MTLBuffer
    private let cheeseIndexBuffer: MTLBuffer
    private let cheeseIndexCount: Int
    private let shadowVertexBuffer: MTLBuffer

    private var lastTime: CFTimeInterval = 0

    init(device: MTLDevice, simulation: CheeseSimulation) {
        self.device = device
        self.simulation = simulation
        self.queue = device.makeCommandQueue()!

        let library = try! device.makeLibrary(source: shaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cheese_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cheese_fragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one              // premultiplied alpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try! device.makeRenderPipelineState(descriptor: descriptor)

        let loader = MTKTextureLoader(device: device)
        cheeseTexture = try! loader.newTexture(name: "pudding", scaleFactor: 1, bundle: nil,
                                               options: [.SRGB: false])
        shadowTexture = Self.makeShadowTexture(device: device)

        // 격자 → 삼각형 인덱스 (한 번만 만들면 됨)
        let cols = simulation.cols, rows = simulation.rows, nx = simulation.nx
        var indices: [UInt16] = []
        indices.reserveCapacity(cols * rows * 6)
        for y in 0..<rows {
            for x in 0..<cols {
                let i = UInt16(y * nx + x)
                let right = i + 1
                let up = i + UInt16(nx)
                let upRight = up + 1
                indices.append(contentsOf: [i, right, up, right, upRight, up])
            }
        }
        cheeseIndexCount = indices.count
        cheeseIndexBuffer = device.makeBuffer(bytes: indices,
                                              length: indices.count * MemoryLayout<UInt16>.stride)!
        cheeseVertexBuffer = device.makeBuffer(length: simulation.vertexCount * MemoryLayout<Vertex>.stride)!
        shadowVertexBuffer = device.makeBuffer(length: 4 * MemoryLayout<Vertex>.stride)!

        super.init()
    }

    /// 부드러운 원형 그라데이션 그림자 텍스처
    private static func makeShadowTexture(device: MTLDevice) -> MTLTexture {
        let size = 256
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let dx = (Float(x) / Float(size - 1)) * 2 - 1
                let dy = (Float(y) / Float(size - 1)) * 2 - 1
                let d = sqrtf(dx * dx + dy * dy)
                let t = max(0, 1 - d)
                let alpha = UInt8(min(1, t * t * 1.4) * 110)   // 중심 알파 ~0.43
                let p = (y * size + x) * 4
                pixels[p + 3] = alpha   // premultiplied black: rgb = 0
            }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: size, height: size,
                                                                  mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)!
        texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: size * 4)
        return texture
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - lastTime, 0), 1.0 / 30.0))
        lastTime = now

        #if DEBUG
        simulation.runAutoStretchDemoIfNeeded(now: now)
        #endif
        simulation.step(dt: dt)

        let viewSize = view.bounds.size
        guard viewSize.width > 0, viewSize.height > 0,
              let drawable = view.currentDrawable,
              let passDescriptor = view.currentRenderPassDescriptor,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor)
        else { return }

        let layout = CheeseLayout(viewSize: viewSize)

        func ndc(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> {
            SIMD2(Float(x / viewSize.width * 2 - 1), Float(1 - y / viewSize.height * 2))
        }

        // 그림자 쿼드 — 치즈가 퍼진 만큼 옆으로 늘어나고 옅어진다
        let spread = CGFloat(simulation.horizontalSpread)
        let shadowW = layout.rect.width * 0.82 * spread
        let shadowH = layout.rect.height * 0.17
        let shadowCX = layout.rect.midX
        let shadowCY = layout.rect.maxY + layout.rect.height * 0.045
        let shadowAlpha = Float(max(0.4, 1.35 - 0.35 * spread))
        var shadowVerts = [
            Vertex(position: ndc(shadowCX - shadowW / 2, shadowCY - shadowH / 2), uv: SIMD2(0, 0)),
            Vertex(position: ndc(shadowCX + shadowW / 2, shadowCY - shadowH / 2), uv: SIMD2(1, 0)),
            Vertex(position: ndc(shadowCX - shadowW / 2, shadowCY + shadowH / 2), uv: SIMD2(0, 1)),
            Vertex(position: ndc(shadowCX + shadowW / 2, shadowCY + shadowH / 2), uv: SIMD2(1, 1)),
        ]
        shadowVertexBuffer.contents().copyMemory(from: &shadowVerts,
                                                 byteCount: 4 * MemoryLayout<Vertex>.stride)

        // 치즈 메시 — 시뮬레이션의 현재 정점 위치로 갱신
        let vertices = cheeseVertexBuffer.contents().bindMemory(to: Vertex.self,
                                                                capacity: simulation.vertexCount)
        for i in 0..<simulation.vertexCount {
            let u = simulation.pos[i]
            let px = layout.rect.minX + CGFloat(u.x) * layout.rect.width
            let py = layout.rect.maxY - CGFloat(u.y) * layout.rect.height
            let uvHome = simulation.home[i]
            vertices[i] = Vertex(position: ndc(px, py),
                                 uv: SIMD2(uvHome.x, 1 - uvHome.y))
        }

        encoder.setRenderPipelineState(pipeline)

        var alpha = shadowAlpha
        encoder.setVertexBuffer(shadowVertexBuffer, offset: 0, index: 0)
        encoder.setFragmentBytes(&alpha, length: MemoryLayout<Float>.stride, index: 0)
        encoder.setFragmentTexture(shadowTexture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        alpha = 1
        encoder.setVertexBuffer(cheeseVertexBuffer, offset: 0, index: 0)
        encoder.setFragmentBytes(&alpha, length: MemoryLayout<Float>.stride, index: 0)
        encoder.setFragmentTexture(cheeseTexture, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: cheeseIndexCount,
                                      indexType: .uint16, indexBuffer: cheeseIndexBuffer,
                                      indexBufferOffset: 0)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
