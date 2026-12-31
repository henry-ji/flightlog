#version 300 es
precision highp float;
uniform highp sampler2D land;
uniform vec4 viewport;
uniform vec4 lenses[12];
uniform int lensCount;
uniform vec3 rightAxis, upAxis, frontAxis;
uniform bool lightMode;
out vec4 fragColor;
float saturate(float x) { return clamp(x,0.,1.); }
float hashStar(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec4 globe(vec2 px) {
    vec2 p = (px - viewport.xy * 0.5) / viewport.z;
    p.y = -p.y;
    float radius = length(p);
    vec3 atmosphere = vec3(0.14, 0.68, 0.98);
    vec3 sun = normalize(vec3(-0.55, 0.72, 0.33));
    float light = saturate(dot(vec3(p, 0.), sun));
    if (radius > 1.0) {
        vec2 cell = px / (viewport.w * 14.);
        vec2 id = floor(cell);
        vec2 origin = vec2(hashStar(id + 5.0), hashStar(id + 13.0));
        float stars = smoothstep(0.925, 1.0, hashStar(id)) *
                      (1.0 - smoothstep(0., .058, length(fract(cell) - origin)));
        float altitude = radius - 1.;
        float glow = exp(-altitude * 7.) * 0.2 + exp(-altitude * 53.) * 0.48;
        if (lightMode) {
            return vec4(vec3(.92,.96,1.) - vec3(.32,.16,.04) * glow, 1);
        }
        vec3 space = mix(vec3(0.015,0.033,0.076), vec3(0.027,0.089,0.165),
                           saturate(1.0 - length(p - vec2(-0.7, 0.45)) * 0.4));
        return vec4(space + atmosphere * (0.42 + light * 0.85) * glow + stars * 0.6, 1);
    }

    vec3 n = vec3(p, sqrt(max(0., 1. - dot(p, p))));
    vec3 world = n.x * rightAxis + n.y * upAxis + n.z * frontAxis;
    vec2 uv = vec2(0.5 + atan(world.y,world.x) / (2.*3.14159265),
                       0.5 - asin(clamp(world.z,-1.,1.)) / 3.14159265);
    // Project the local east/north tangents to measure one pixel in UV.
    // This stays continuous across the date line and accounts for foreshortening.
    float cosLat = max(length(world.xy), 0.0001);
    vec3 east = vec3(-world.y, world.x, 0.) / cosLat;
    vec3 north = cross(world, east);
    vec2 slope = vec2(dot(east, frontAxis), dot(north, frontAxis)) / max(n.z, inversesqrt(viewport.z));
    vec2 footprint = sqrt(1. + slope * slope) / (3.14159265 * viewport.z * vec2(2. * cosLat, 1.));
    vec2 texels = footprint * vec2(textureSize(land, 0));
    float lod = max(0., log2(max(texels.x, texels.y)));
    vec2 steps = clamp(footprint, vec2(0.00012, 0.00024), vec2(0.01, 0.02));
    float terrain = textureLod(land, uv, lod).r;
    vec2 x = vec2(steps.x, 0.), y = vec2(0., steps.y);
    float coast = abs(textureLod(land, uv+x, lod).r - textureLod(land, uv-x, lod).r)
                + abs(textureLod(land, uv+y, lod).r - textureLod(land, uv-y, lod).r);
    float lighting = saturate(dot(sun,n)*0.65 + 0.45);
    vec3 sea = mix(vec3(.018,.048,.116), vec3(.048,.185,.288), lighting);
    vec3 earth = mix(vec3(.05,.16,.23), vec3(.10,.37,.47), lighting);
    vec3 color = mix(sea, earth, terrain);
    vec2 gridScale = vec2(24,12);
    vec2 grid = abs(fract(uv * gridScale + 0.5) - 0.5) / (gridScale * steps);
    float trace = 1.0 - smoothstep(0., 0.95, min(grid.x, grid.y));
    if (lightMode) {
        sea = mix(vec3(.46,.70,.84), vec3(.76,.90,.98), lighting);
        earth = mix(vec3(.32,.59,.57), vec3(.66,.82,.72), lighting);
        color = mix(sea,earth,terrain) - vec3(.08,.12,.12) *
                (trace * .45 * smoothstep(.05,.40,n.z) + min(coast,1.));
        return vec4(mix(color,vec3(.24,.55,.76),pow(1.-n.z,3.8)),1);
    }
    color += trace * vec3(0.04,0.08,0.10) * smoothstep(0.05,0.40,n.z);
    color += min(coast,1.) * atmosphere * (0.14 + lighting*0.16);
    color += atmosphere * (0.21 + 0.50 * lighting) * pow(1. - n.z, 3.8);
    color += vec3(.44,.8,1.) * smoothstep(0.990,1.,radius) * (0.33 + lighting*0.55);
    return vec4(color,1);
}

// In-place lens pass on the terrain. Reject pixels outside each control before sampling.
void main() {
    vec2 px = vec2(gl_FragCoord.x,viewport.y-gl_FragCoord.y);
    for (int i=0;i<lensCount;i++) {
        vec4 lens=lenses[i];
        vec2 v=px-lens.xy;
        if (any(greaterThanEqual(abs(v),lens.zw))) continue;
        float radius=min(lens.z,lens.w);
        vec2 d=v-clamp(v,-lens.zw+radius,lens.zw-radius);
        float depth=(radius-length(d))/viewport.w;
        if (depth<=0.) continue;
        float edge=1.-smoothstep(0.,12.,depth);
        vec2 n=d/max(length(d),1.);
        vec2 sampleAt=px-n*edge*7.*viewport.w-v*.045;
        vec2 delta=vec2((3.4-2.7*edge)*viewport.w,0.);
        vec3 color=.25*(globe(sampleAt-delta).rgb+globe(sampleAt+delta).rgb+
                        globe(sampleAt-delta.yx).rgb+globe(sampleAt+delta.yx).rgb);
        float highlight=pow(abs(dot(n,vec2(.6,.8))),6.)*edge;
        fragColor=vec4(color+highlight*vec3(.19,.22,.24),1.);
        return;
    }
    fragColor=globe(px);
}
