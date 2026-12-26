#version 440
/* The old screen, erased from `origin` outwards. Compiled by vitrina.nix. */
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;
    float feather;
    float fade;     // 0..1 for a plain fade, below 0 for the wave
    vec2 size;
    vec2 origin;
    vec4 glow;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    if (fade >= 0.0) {
        fragColor = vec4(texture(source, qt_TexCoord0).rgb, 1.0) * (1.0 - fade) * qt_Opacity;
        return;
    }
    vec2 v = qt_TexCoord0 * size - origin;
    float d = length(v);
    float x = (d - radius) / feather;
    float keep = smoothstep(0.0, 1.0, x);
    // the front bends what it passes over and carries a little of the new accent
    float rim = exp(-pow((x - 0.5) * 3.0, 2.0));
    vec2 uv = clamp(qt_TexCoord0 - v / max(d, 1.0) * rim * 14.0 / size, 0.0, 1.0);
    float g = rim * 0.3;
    vec4 old = vec4(texture(source, uv).rgb, 1.0) * keep;
    fragColor = (vec4(glow.rgb, 1.0) * g + old * (1.0 - g)) * qt_Opacity;
}
