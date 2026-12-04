shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled;

// Scrolling water for the sea plane and the waterfalls.
// Uses world-space coordinates, so it works whatever the mesh UVs are.

uniform sampler2D water_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(0.55, 0.85, 1.0, 0.72);
uniform float tile_size = 7.0;
uniform vec2 flow_a = vec2(0.020, 0.010);
uniform vec2 flow_b = vec2(-0.014, 0.017);
uniform bool waterfall = false;
uniform float fall_speed = 0.55;

varying vec3 wpos;

void vertex() {
    wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
    vec2 uv;
    vec2 uv2;
    if (waterfall) {
        uv = vec2(wpos.x + wpos.z, wpos.y) / tile_size + vec2(0.0, TIME * fall_speed);
        uv2 = vec2(wpos.x - wpos.z, wpos.y) / (tile_size * 0.7) + vec2(0.13, TIME * fall_speed * 1.3);
    } else {
        uv = wpos.xz / tile_size + flow_a * TIME;
        uv2 = wpos.xz / (tile_size * 0.73) + flow_b * TIME;
    }
    vec3 c1 = texture(water_tex, uv).rgb;
    vec3 c2 = texture(water_tex, uv2).rgb;
    vec3 c = (c1 + c2) * 0.5;
    ALBEDO = c * tint.rgb * 1.15;
    ALPHA = tint.a;
    ROUGHNESS = 0.15;
}
