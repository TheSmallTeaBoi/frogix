#version 440

// A round window onto a picture, edged with three rings of the palette. With
// hole set it is the other way round: a round hole growing in the picture.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec2 origin;
    float radius;
    float ring;
    float hole;
    vec4 first;
    vec4 second;
    vec4 third;
};

layout(binding = 1) uniform sampler2D source;

void main() {
    float d = distance(qt_TexCoord0 * size, origin);
    // how far inside the visible part this pixel is
    float depth = hole > 0.5 ? d - radius : radius - d;
    vec4 c = texture(source, qt_TexCoord0);
    c = mix(first, c, clamp(depth - ring, 0.0, 1.0));
    c = mix(second, c, clamp(depth - ring * 0.66, 0.0, 1.0));
    c = mix(third, c, clamp(depth - ring * 0.33, 0.0, 1.0));
    fragColor = c * clamp(depth + 0.5, 0.0, 1.0) * qt_Opacity;
}
