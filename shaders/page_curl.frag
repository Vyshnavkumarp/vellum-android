#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uProgress;   // 0.0 (flat) -> 1.0 (turned)
uniform float uCurlAngle;  // slight tilt in radians
uniform float uRadius;     // cylinder radius in normalized coords (e.g. 0.14)

uniform sampler2D uFrontTex;
uniform sampler2D uBackTex;

out vec4 fragColor;

const float PI = 3.14159265359;

void main() {
    vec2 fragCoord = FlutterFragCoord().xy;
    vec2 uv = fragCoord / max(uSize, vec2(1.0));
    vec4 result = texture(uFrontTex, clamp(uv, 0.0, 1.0));

    if (uProgress > 0.001) {
        // Cylinder axis sweeps from right edge (1.05) across to (-0.35)
        float axisX = mix(1.05, -0.35, uProgress);
        float tilt = (uv.y - 0.5) * uCurlAngle;
        float d = (uv.x + tilt) - axisX;

        if (d > uRadius) {
            // Revealed next page underneath with soft cast shadow near the cylinder
            float shadowDist = clamp((d - uRadius) / (uRadius * 1.8), 0.0, 1.0);
            float shadow = mix(0.62, 1.0, smoothstep(0.0, 1.0, shadowDist));
            vec4 backCol = texture(uBackTex, clamp(uv, 0.0, 1.0));
            result = vec4(backCol.rgb * shadow, backCol.a);
        } else if (d > 0.0) {
            // Inside the 3D cylinder deformation zone
            float ratio = clamp(d / max(uRadius, 0.001), 0.0, 1.0);
            float theta = asin(ratio);

            float arcFront = uRadius * theta;
            float sampleXFront = axisX + arcFront - tilt;

            float arcBack = uRadius * (PI - theta);
            float sampleXBack = axisX + arcBack - tilt;

            if (sampleXBack <= 1.0 && sampleXBack >= 0.0) {
                vec2 curledUv = vec2(sampleXBack, uv.y);
                vec4 tex = texture(uFrontTex, clamp(curledUv, 0.0, 1.0));
                float shade = 0.78 + 0.18 * sin(theta);
                vec3 paperBack = mix(tex.rgb, vec3(0.95, 0.93, 0.89), 0.65) * shade;
                result = vec4(paperBack, 1.0);
            } else if (sampleXFront <= 1.0 && sampleXFront >= 0.0) {
                vec2 frontUv = vec2(sampleXFront, uv.y);
                vec4 tex = texture(uFrontTex, clamp(frontUv, 0.0, 1.0));
                float highlight = 0.88 + 0.14 * cos(theta);
                result = vec4(clamp(tex.rgb * highlight, 0.0, 1.0), tex.a);
            } else {
                result = texture(uBackTex, clamp(uv, 0.0, 1.0));
            }
        }
    }

    fragColor = result;
}
