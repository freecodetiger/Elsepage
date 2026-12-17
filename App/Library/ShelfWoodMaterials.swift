import SwiftUI
import RealityKit
import MetalPerformanceShaders
import os

enum ShelfWoodPalette {
    /// Deep mahogany wall backdrop matching the 3D cabinet seamlessly before ARView's first frame.
    static func bookcaseWall(dark: Bool) -> Color {
        dark
            ? Color(red: 0.08, green: 0.04, blue: 0.03)
            : Color(red: 0.13, green: 0.06, blue: 0.04)
    }
}

/// Only attach the post-process while the book is clear of its neighbours.
/// The render callback runs off the main actor and never reads the scene graph.
@MainActor
final class PickupDepthFocus {
    private weak var view: ARView?
    private let parameters = OSAllocatedUnfairLock(initialState: SIMD2<Float>.zero)
    private var active = false
    private var filter: ShelfDepthFilter?

    init() {
        // Compile before the first pickup, away from the scrolling and render threads.
        let warmup = Task.detached(priority: .utility) { ShelfDepthFilter.make() }
        Task { [weak self] in
            let ready = await warmup.value
            self?.filter = ready
            self?.refreshCallback()
        }
    }

    func install(on view: ARView) {
        if active { self.view?.renderCallbacks.postProcess = nil }
        self.view = view
        refreshCallback()
    }

    func update(amount: Float, splitDistance: Float) {
        let enabled = amount > 0 && splitDistance.isFinite && splitDistance > 0
        parameters.withLock { $0 = SIMD2(enabled ? min(1, amount) : 0, splitDistance) }
        guard enabled != active else { return }
        active = enabled
        refreshCallback()
    }

    private func refreshCallback() {
        guard let view else { return }
        guard active, let filter else {
            view.renderCallbacks.postProcess = nil
            return
        }
        view.renderCallbacks.postProcess = { @Sendable [parameters] context in
            filter.encode(context, parameters.withLock { $0 })
        }
    }
}

private struct ShelfDepthFilter: Sendable {
    let depthMask: any MTLComputePipelineState
    let scalarMask: any MTLComputePipelineState
    let depthComposite: any MTLComputePipelineState
    let scalarComposite: any MTLComputePipelineState

    static func make() -> Self? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            func pipeline(_ name: String) throws -> any MTLComputePipelineState {
                guard let function = library.makeFunction(name: name) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return try device.makeComputePipelineState(function: function)
            }
            return try Self(depthMask: pipeline("depthMask"), scalarMask: pipeline("scalarMask"),
                            depthComposite: pipeline("depthComposite"), scalarComposite: pipeline("scalarComposite"))
        } catch {
            Logger().error("Shelf depth filter unavailable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func encode(_ frame: ARView.PostProcessContext, _ input: SIMD2<Float>) {
        let source = frame.sourceColorTexture
        let depth = frame.sourceDepthTexture
        let target = frame.targetColorTexture
        let buffer = frame.commandBuffer
        guard input.x > 0, depth.textureType == .type2D, depth.width > 1,
              source.width == target.width, source.height == target.height else {
            if let copy = buffer.makeBlitCommandEncoder() {
                copy.copy(from: source, to: target)
                copy.endEncoding()
            }
            return
        }

        // Convert the separating plane to the frame's actual device Z convention.
        let projection = frame.projection
        let clip = projection * SIMD4<Float>(0, 0, -input.y, 1)
        let reverse = projection.columns.3.z > 0
        var settings = SIMD4<Float>(input.x, clip.z / clip.w, reverse ? -1 : 1, 0)
        let mask: any MTLComputePipelineState
        let composite: any MTLComputePipelineState
        switch depth.pixelFormat {
        case .depth32Float, .depth32Float_stencil8, .depth16Unorm:
            mask = depthMask
            composite = depthComposite
        default:
            mask = scalarMask
            composite = scalarComposite
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: (source.width + 3) / 4,
            height: (source.height + 3) / 4, mipmapped: false
        )
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .shaderWrite]
        // Scratch belongs to this command buffer, including on resize or concurrent frames.
        let masked = MPSTemporaryImage(commandBuffer: buffer, textureDescriptor: descriptor)
        let blurred = MPSTemporaryImage(commandBuffer: buffer, textureDescriptor: descriptor)
        defer {
            masked.readCount = 0
            blurred.readCount = 0
        }
        func dispatch(_ pipeline: any MTLComputePipelineState, _ output: any MTLTexture,
                      blurredShelf: (any MTLTexture)? = nil) {
            guard let encoder = buffer.makeComputeCommandEncoder() else { return }
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(source, index: 0)
            encoder.setTexture(depth, index: 1)
            encoder.setTexture(output, index: 2)
            if let blurredShelf { encoder.setTexture(blurredShelf, index: 3) }
            encoder.setBytes(&settings, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.dispatchThreads(MTLSize(width: output.width, height: output.height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
            encoder.endEncoding()
        }
        dispatch(mask, masked.texture)
        let gaussian = MPSImageGaussianBlur(device: frame.device, sigma: 2.5)
        gaussian.edgeMode = .clamp
        gaussian.encode(commandBuffer: buffer, sourceTexture: masked.texture, destinationTexture: blurred.texture)
        dispatch(composite, target, blurredShelf: blurred.texture)
    }

    // Mask the foreground BEFORE filtering and divide by the surviving background
    // weight afterwards. Never sample the book into the shelf's blurred colours.
    private static let source = "#include <metal_stdlib>\nusing namespace metal;\n"
        + kernels(name: "depth", type: "depth2d<float>")
        + kernels(name: "scalar", type: "texture2d<float, access::read>")

    private static func kernels(name: String, type: String) -> String {
        """
    bool \(name)IsShelf(\(type) depth, uint2 p, uint2 size, float4 settings) {
        float2 scale = float2(depth.get_width(), depth.get_height()) / float2(size);
        uint2 q = uint2((float2(p) + 0.5f) * scale);
        float z = float4(depth.read(q)).x;
        return (z - settings.y) * settings.z >= 0.0f;
    }
    kernel void \(name)Mask(texture2d<half, access::read> image [[texture(0)]],
                            \(type) depth [[texture(1)]],
                            texture2d<half, access::write> output [[texture(2)]],
                            constant float4 &settings [[buffer(0)]], uint2 cell [[thread_position_in_grid]]) {
        const uint2 size(image.get_width(), image.get_height());
        half4 sum = 0;
        for (uint y = 0; y < 4; ++y) {
            for (uint x = 0; x < 4; ++x) {
                uint2 p = min(cell * 4u + uint2(x,y), size - 1u);
                if (\(name)IsShelf(depth, p, size, settings))
                    sum += half4(image.read(p).rgb, 1.0h);
            }
        }
        output.write(sum / 16.0h, cell);
    }
    kernel void \(name)Composite(texture2d<half, access::read> image [[texture(0)]],
                          \(type) depth [[texture(1)]],
                          texture2d<half> blurred [[texture(3)]],
                          texture2d<half, access::write> output [[texture(2)]],
                          constant float4 &settings [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        constexpr sampler linearFilter(coord::pixel, address::clamp_to_edge, filter::linear);
        half4 original = image.read(p);
        if (!\(name)IsShelf(depth, p, uint2(image.get_width(), image.get_height()), settings)) {
            output.write(original, p);
            return;
        }
        half4 shelf = blurred.sample(linearFilter, (float2(p) + 0.5f) / 4.0f);
        if (shelf.a > 0.001h)
            original.rgb = mix(original.rgb, shelf.rgb / shelf.a * 0.60h, half(settings.x));
        output.write(original, p);
    }

    """
    }
}
