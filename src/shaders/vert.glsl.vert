#version 450

layout(location = 0) in vec2 inPosition;
layout(location = 1) in float heading_in;

layout(location = 0) out float heading_out;

void main() {
    gl_Position = vec4(inPosition * 2 - 1, 0, 1);
    heading_out = heading_in;
    gl_PointSize = 1;
}
