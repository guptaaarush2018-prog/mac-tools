import SpriteKit

@MainActor
enum Shaders {
    private static let noise = """
    float hash(vec2 p) {
        p = fract(p * vec2(123.34, 345.45));
        p += dot(p, p + 34.345);
        return fract(p.x * p.y);
    }
    float noise(vec2 p) {
        vec2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
                   mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
    }
    float fbm(vec2 p) {
        return 0.53 * noise(p) + 0.27 * noise(p * 2.1 + 7.3) + 0.2 * noise(p * 4.3 + 3.1);
    }
    """

    /// Flames. `a_power` runs from 0 (out) to about 1.4 (flaring), `a_seed` keeps
    /// layers from moving in step. `a_time` is in seconds; SpriteKit's own `u_time`
    /// stood still in testing.
    static let fire: SKShader = {
        let shader = SKShader(source: noise + """
        void main() {
            float power = a_power;
            float t = a_time + a_seed;
            float x = v_tex_coord.x * 2.0 - 1.0;
            float y = v_tex_coord.y / max(power * 0.60, 0.001);
            // Sway grows with height, so the base stays planted.
            x += (fbm(vec2(x * 1.4 + a_seed, y * 1.6 - t * 1.5)) - 0.5) * 0.95 * smoothstep(0.0, 0.9, y);
            float n = fbm(vec2(x * 3.6 + a_seed * 3.0, y * 2.1 - t * 2.6));
            // Tongues: the flame reaches higher in the middle, broken up by noise.
            float width = 0.72 * sqrt(max(0.0, 1.0 - y * 0.72)) * smoothstep(-0.12, 0.16, y);
            float body = 1.0 - abs(x) / max(width, 0.001);
            float heat = body * 1.25 + (n - 0.5) * 2.1 * smoothstep(0.0, 0.5, y) - y * 0.62 + 0.10;
            float edge = min(v_tex_coord.x, 1.0 - v_tex_coord.x);
            float alpha = smoothstep(0.02, 0.24, heat) * smoothstep(0.0, 0.05, edge)
                * smoothstep(0.0, 0.05, v_tex_coord.y) * (1.0 - smoothstep(0.85, 1.0, v_tex_coord.y));
            vec3 color = mix(vec3(0.80, 0.10, 0.02), vec3(1.0, 0.42, 0.04), smoothstep(0.05, 0.42, heat));
            color = mix(color, vec3(1.0, 0.76, 0.18), smoothstep(0.36, 0.78, heat));
            color = mix(color, vec3(1.0, 0.96, 0.72), smoothstep(0.80, 1.35, heat));
            gl_FragColor = vec4(color, 1.0) * alpha * smoothstep(0.0, 0.15, power) * v_color_mix.a;
        }
        """)
        shader.attributes = ["a_power", "a_time"].map { SKAttribute(name: $0, type: .float) } + [SKAttribute(name: "a_seed", type: .float)]
        return shader
    }()

    /// Eats an icon away from the bottom up, with a charred, glowing edge. `a_burn` is 0...1.
    static let burn: SKShader = {
        let shader = SKShader(source: noise + """
        void main() {
            vec4 icon = texture2D(u_texture, v_tex_coord);
            float grain = fbm(v_tex_coord * 6.0 + a_seed);
            float left = grain * 0.75 + v_tex_coord.y * 0.45 - a_burn * 1.32 + 0.06;
            float keep = smoothstep(0.0, 0.015, left);
            float soot = 1.0 - smoothstep(0.05, 0.30, left);
            float glow = (1.0 - smoothstep(0.0, 0.07, left)) * smoothstep(0.0, 0.05, a_burn);
            vec3 color = mix(icon.rgb, vec3(0.07, 0.04, 0.03) * icon.a, soot * 0.92 * smoothstep(0.0, 0.1, a_burn));
            color = mix(color, vec3(1.0, 0.58, 0.12) * icon.a, glow);
            gl_FragColor = vec4(color, icon.a) * keep * v_color_mix.a;
        }
        """)
        shader.attributes = [SKAttribute(name: "a_burn", type: .float), SKAttribute(name: "a_seed", type: .float)]
        return shader
    }()
}

extension SKSpriteNode {
    func set(_ attribute: String, _ value: CGFloat) {
        setValue(SKAttributeValue(float: Float(value)), forAttribute: attribute)
    }
}
