#version 450

layout(location = 0) in float heading;

layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(1.); //, cos(heading) / 2 + 0.5, sin(heading) / 2 + 0.5, 1.);
}
