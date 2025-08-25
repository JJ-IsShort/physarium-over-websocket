const std = @import("std");
const gpu = std.gpu;

const Point = struct {
    x: f32 = 0,
    y: f32 = 0,
    heading: f32 = 0,
};

inline fn storageBuffer(comptime T: type, comptime set: u32, comptime binding: u32) [*]addrspace(.storage_buffer) T {
    return asm volatile (
        \\%p = OpVariable %P StorageBuffer
        \\     OpDecorate %p DescriptorSet $set
        \\     OpDecorate %p Binding $binding
        : [p] "" (-> [*]addrspace(.storage_buffer) T),
        : [T] "t" (T),
          [P] "t" (*addrspace(.storage_buffer) T),
          [set] "c" (set),
          [binding] "c" (binding),
    );
}

extern const points: [*]Point addrspace(.storage_buffer);
extern const frame_uniforms: struct {
    dt: f32,
} addrspace(.uniform);

export fn main() callconv(.spirv_kernel) void {
    //const points = storageBuffer(Point, 1, 0);
    gpu.binding(&frame_uniforms, 2, 0);

    const points_index = gpu.global_invocation_id[0];
    var point = points[points_index];
    point.x += 0.002; // frame_uniforms.dt;
    points[points_index] = point;
}
