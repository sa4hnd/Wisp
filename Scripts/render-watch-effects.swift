// Run from the project root with 'swift Scripts/render-watch-effects.swift'.
// watchOS has no SwiftUI ShaderLibrary. Bake the two iPhone shaders on the
// Mac GPU so the watch can play small animation strips without a network.
import Foundation
import Metal
import ImageIO
import CoreGraphics

let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let source = try String(contentsOfFile: "Prism/UsageEffects.metal", encoding: .utf8)
let shader = source.replacingOccurrences(of: "[[ stitchable ]]", with: "static") + """

kernel void watchStrip(device uchar4 *pixels [[buffer(0)]],
                       constant uint &effect [[buffer(1)]],
                       uint2 xy [[thread_position_in_grid]],
                       uint2 size [[threads_per_grid]]) {
    uint height = size.y / 48;
    uint frame = xy.y / height;
    float4 bounds = float4(0, 0, size.x, height) / 2;
    float2 pos = (float2(xy.x, xy.y % height) + 0.5) / 2;
    half4 colors[] = { half4(1,.81,.37,1), half4(1,.63,.45,1), half4(.69,.67,1,1),
                       half4(1,.65,.21,1), half4(1,.35,.28,1), half4(1,.56,.39,1) };
    half4 tint = colors[effect < 3 ? effect : effect - 3];
    float time = 0.7 + float(frame) / 16;
    half4 rgba = effect < 3 ? wispAurora(pos, bounds, time, tint)
                            : wispFlame(pos, bounds, time, tint, effect == 8 ? 0 : 1,
                                        effect == 6 ? .55 : effect == 7 ? 1 : 0);
    pixels[xy.y * size.x + xy.x] = uchar4(saturate(rgba) * 255.0h + 0.5h);
}
"""
let library = try device.makeLibrary(source: shader, options: nil)
let state = try device.makeComputePipelineState(function: library.makeFunction(name: "watchStrip")!)
let names = ["badge-pro", "badge-claude", "badge-plus", "bar-pro", "bar-claude", "bar-plus",
             "bar-low", "bar-critical", "bar-empty"]
for (index, name) in names.enumerated() {
    let width = index < 3 ? 152 : 328
    let height = (index < 3 ? 48 : 16) * 48
    let buffer = device.makeBuffer(length: width * height * 4, options: .storageModeShared)!
    let cmd = queue.makeCommandBuffer()!
    let compute = cmd.makeComputeCommandEncoder()!
    var effect = UInt32(index)
    compute.setComputePipelineState(state)
    compute.setBuffer(buffer, offset: 0, index: 0)
    compute.setBytes(&effect, length: 4, index: 1)
    compute.dispatchThreads(.init(width: width, height: height, depth: 1),
                            threadsPerThreadgroup: .init(width: 8, height: 8, depth: 1))
    compute.endEncoding()
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    let data = Data(bytes: buffer.contents(), count: buffer.length)
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: CGDataProvider(data: data as CFData)!, decode: nil,
                        shouldInterpolate: true, intent: .defaultIntent)!
    let url = URL(fileURLWithPath: "Watch/Frames/\(name).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest))
}
