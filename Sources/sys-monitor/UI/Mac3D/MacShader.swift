/// The drawing instructions for the graphics chip.
///
/// Kept as text and compiled when the Sensors tab is first opened, because a Mac
/// with only the command line tools has no compiler for them at build time.
///
/// Two shapes make the whole Mac: a slab with round corners, which with round
/// enough corners is a disc, and a tube bent along a curve. A slab's `kind` says
/// what is drawn on it. Lengths are millimetres; widths of lines are pixels, so
/// they stay thin however close the eye is.
enum MacShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Slab { float4 at; float4 size; float4 color; float4 more; float4 tag; };
    struct Tube { float4 a, b, c, d; float4 color; float4 tag; };
    struct World { float4x4 view; float4x4 lid; float4 eye; float4 clock; float4 pick; float4 look; };
    // at.w corner radius, size.w kind. more: value, glow, turn, edge.
    // tag: part, place in the part, 1 on the lid, 1 when it fades close up.
    // Tube a.w radius, b.w how lively, c.w offset, d.w length between pulses.
    // clock: seconds, turn of the first and the second fan, pulses. pick: part, place, dimming, small-print strength.
    // look: 1 in the dark, shell strength, line width, how much of the lid shows.

    struct Out {
        float4 p [[position]];
        float3 q, n, w;
        float across;
        float3 ext [[flat]]; float4 color [[flat]]; float4 more [[flat]]; float4 tag [[flat]];
        float2 round [[flat]];
    };

    static float2 rim(int i, int s, float2 ext, float r, thread float2 &n) {
        int corner = (i / (s + 1)) % 4; float a = (float(corner) + float(i % (s + 1)) / float(s)) * M_PI_2_F;
        n = float2(cos(a), sin(a));
        float2 sign = corner == 0 ? float2(1, 1) : corner == 1 ? float2(-1, 1) : corner == 2 ? float2(-1, -1) : float2(1, -1);
        return sign * (ext - r) + n * r;
    }

    vertex Out slab(uint v [[vertex_id]], uint i [[instance_id]], constant Slab *all [[buffer(0)]], constant World &w [[buffer(1)]], constant int &s [[buffer(2)]]) {
        Slab b = all[i]; Out o; float3 h = b.size.xyz * 0.5; float r = min(b.at.w, min(h.x, h.z)); int around = 4 * (s + 1);
        int tri = int(v) / 3, k = int(v) % 3, part = tri / around; float2 n; float3 q, up;
        if (part < 2) {                                   // the two faces, each a fan from the middle
            int e = tri % around; float y = part == 0 ? 1 : -1; up = float3(0, y, 0);
            float2 p = k == 0 ? float2(0) : rim((e + k - 1) % around, s, h.xz, r, n); q = float3(p.x, y * h.y, p.y);
        } else {                                          // the wall between them
            int e = (tri - 2 * around) / 2, ext = (tri - 2 * around) % 2;
            int2 c = ext == 0 ? (k == 0 ? int2(0, 0) : k == 1 ? int2(1, 0) : int2(1, 1)) : (k == 0 ? int2(0, 0) : k == 1 ? int2(1, 1) : int2(0, 1));
            float2 p = rim((e + c.x) % around, s, h.xz, r, n); q = float3(p.x, c.y == 1 ? h.y : -h.y, p.y); up = float3(n.x, 0, n.y);
        }
        float4 at = float4(b.at.xyz + q, 1), dir = float4(up, 0);
        if (b.tag.z > 0.5) { at = w.lid * at; dir = w.lid * dir; }
        o.p = w.view * at; o.q = q; o.n = up; o.w = at.xyz; o.ext = h; o.color = b.color; o.more = b.more; o.tag = b.tag;
        o.round = float2(r, b.size.w); o.across = dot(normalize(w.eye.xyz - at.xyz), normalize(dir.xyz));
        return o;
    }

    static float3 heat(float t) {
        float3 s[5] = { float3(.25, .52, 1), float3(.10, .76, .80), float3(1, .77, .16), float3(1, .47, .10), float3(1, .17, .22) };
        float x = clamp(t, 0., 1.) * 4; int i = min(int(x), 3); return mix(s[i], s[i + 1], x - i);
    }
    // 1 on a line `wide` pixels across where d is nought.
    static float line(float d, float wide) { float f = max(fwidth(d), 1e-5); return 1 - smoothstep(wide * 0.5 - 0.5, wide * 0.5 + 0.7, abs(d) / f); }

    fragment float4 slabColor(Out i [[stage_in]], constant World &w [[buffer(1)]], constant float *grid [[buffer(3)]]) {
        bool top = abs(i.n.y) > 0.5; float2 p = i.q.xz, h = i.ext.xz; float r = i.round.x; int kind = int(i.round.y + 0.5);
        float2 e = abs(p) - h + r; float d = length(max(e, 0.)) + min(max(e.x, e.y), 0.) - r;   // below nought inside
        float dark = w.look.x, wide = w.look.z, glow = i.more.y;
        float3 c = i.color.rgb; float a = i.color.a, add = 0;
        float edge = top ? line(d, wide * 1.6) : max(line(i.q.y - i.ext.y, wide * 1.3), line(i.q.y + i.ext.y, wide * 1.3));
        float shade = top ? 1.0 : 0.62 + 0.2 * i.n.x; float skim = pow(1 - saturate(abs(i.across)), 3.);

        // Drawn without hiding what is behind them, these have one face each and no more.
        if (kind >= 2 && kind <= 4 && i.n.y < 0.5) discard_fragment();
        if (kind == 1 && top) {                            // a fan, seen from above
            float R = min(h.x, h.y), l = length(p) / R, turn = i.more.z < 0.5 ? w.clock.y : w.clock.z;
            float t = atan2(p.y, p.x) * (i.more.z < 0.5 ? 1 : -1) + l * 1.5 - turn, f = fract(t * 29 / (2 * M_PI_F));
            float blur = saturate(i.more.x * 0.7), blade = mix(smoothstep(.12, .3, f) * smoothstep(.95, .7, f), .5, blur * .75);
            float body = l < .3 ? .75 : smoothstep(.3, .42, l) * blade * (.45 + .55 * l);
            c *= .35 + body; a = l < .3 ? .95 : .30 + .55 * blade;
            float around = atan2(p.x, -p.y) / (2 * M_PI_F) + .5, arc = smoothstep(.90, .915, l) * (l < .985 ? 1 : 0);
            edge = max(line((l - .3) * R, wide * 1.4), line(d, wide * 1.6));
            c = mix(c, i.color.rgb * .55, arc * .8); if (around < i.more.x) { c = mix(c, i.color.rgb * 1.15 + .12, arc); a = max(a, arc); }
        } else if (kind == 2 && i.n.y > 0.5) {             // the display, warm where its sensors are
            float2 s = p / h * .5 + .5, at = float2(s.x * 5 - .5, s.y * 3 - .5); int2 lo = int2(floor(at)); float2 f = smoothstep(0., 1., at - float2(lo));
            float v[4]; float weight[4] = { (1 - f.x) * (1 - f.y), f.x * (1 - f.y), (1 - f.x) * f.y, f.x * f.y }; float sum = 0, whole = 0;
            for (int k = 0; k < 4; k++) { int x = clamp(lo.x + k % 2, 0, 4), y = clamp(lo.y + k / 2, 0, 2); v[k] = grid[y * 5 + x]; if (v[k] >= 0) { sum += v[k] * weight[k]; whole += weight[k]; } }
            float t = whole > 0 ? sum / whole : -1; c = t < 0 ? i.color.rgb : heat(t); a = t < 0 ? .10 : mix(.52, .46, dark);
            float bands = t < 0 ? 0 : line(fract(t * 14) - .5, wide * 1.1) * smoothstep(.0002, .0012, fwidth(t));   // no line where it is all one warmth
            c = mix(c, dark > .5 ? c * 1.35 + .1 : c * .55, bands * .55); a = max(a, bands * .55);
            float2 cell = s * float2(5, 3), away = abs(fract(cell) - .5); float mark = max(line(.5 - away.x, wide), line(.5 - away.y, wide)); a = max(a, mark * .30);
            int here = clamp(int(cell.y), 0, 2) * 5 + clamp(int(cell.x), 0, 4);
            if (int(w.pick.x + .5) == int(i.tag.x + .5) && w.pick.x > .5) { bool mine = w.pick.y < -.5 || here == int(w.pick.y + .5); a = mine ? min(a + .22, .9) : a * .7; }
            if (i.across < 0) a *= .45;                    // from behind, through the back of the lid
            edge = 0;
        } else if (kind == 3 && top) {                     // light that lies on the board round something warm
            float l = length(p / h); float g = pow(saturate(1 - l), 2.2); return float4(c * g * a, g * a * (1 - dark));
        } else if (kind == 4 && top) {                     // a wave going out from an aerial
            float l = length(p) / min(h.x, h.y); if (l > 1) discard_fragment();
            float ring = fract(l * 3 - w.clock.x * .55 * i.more.z), g = smoothstep(.80, .97, ring) * (1 - smoothstep(.97, 1., ring)) * (1 - l) * a * i.more.x;
            return float4(c * g, g * (1 - dark * .6));
        } else if (kind == 5 && i.n.y > 0.5) {             // a chip with rows of cells etched in it
            float2 pitch = max(float2(i.more.z), .4); float2 s = p / pitch, g = abs(fract(s) - .5); float etch = max(line(.5 - g.x, wide * .8), line(.5 - g.y, wide * .8)) * (d < -.35 ? 1 : 0);
            float near = saturate(.30 / max(fwidth(s.x), 1e-4) * .25); c = mix(c, c * 1.5 + .08, etch * .5 * near);
        }
        if (kind == 9) {                                   // glass: nothing but its edges
            float body = .035 + .22 * skim; a = max(edge * i.more.w, body) * i.color.a; return float4(c * a, a * mix(1., .55, dark)) * (i.tag.w > .5 ? w.look.y : 1.) * (i.tag.z > .5 ? w.look.w : 1.);
        }
        c = c * shade * (1 + glow * dark * .22) + c * skim * .25;
        c = mix(c, dark > .5 ? c * 1.25 + .22 : c * .45, edge * i.more.w); a = max(a, edge * i.more.w * .95);
        int part = int(i.tag.x + .5), pick = int(w.pick.x + .5);
        if (pick > 0) {
            bool mine = part == pick && (w.pick.y < -.5 || abs(i.tag.y - w.pick.y) < .5);
            if (mine) { c = mix(c, dark > .5 ? float3(1) : float3(0), edge * (w.pick.y < -.5 ? .45 : .9)); a = max(a, edge); add = glow * .15; } else { float k = 1 - w.pick.z; c = mix(float3(dot(c, float3(.33))) * .6, c, k); a *= mix(.55, 1., k); }
        }
        if (i.tag.w > .5) a *= w.look.y;
        if (i.tag.z > .5) a *= w.look.w;
        return float4(c * a, saturate(a - add * dark));
    }

    struct Line { float4 p [[position]]; float along, round, t; float4 color [[flat]]; float4 flow [[flat]]; float4 tag [[flat]]; };
    vertex Line tube(uint v [[vertex_id]], uint i [[instance_id]], constant Tube *all [[buffer(0)]], constant World &w [[buffer(1)]], constant int &steps [[buffer(2)]]) {
        Tube b = all[i]; int face = int(v) / 6, k = int(v) % 6, s = face / 6, side = face % 6; int2 c[6] = { int2(0,0), int2(1,0), int2(1,1), int2(0,0), int2(1,1), int2(0,1) };
        float t = float(s + c[k].x) / float(steps), u = 1 - t, a = float(side + c[k].y) / 6 * 2 * M_PI_F;
        float3 at = u*u*u*b.a.xyz + 3*u*u*t*b.b.xyz + 3*u*t*t*b.c.xyz + t*t*t*b.d.xyz;
        float3 dir = normalize(3*u*u*(b.b.xyz - b.a.xyz) + 6*u*t*(b.c.xyz - b.b.xyz) + 3*t*t*(b.d.xyz - b.c.xyz) + float3(1e-5, 0, 0));
        float3 x = normalize(cross(dir, abs(dir.y) > .9 ? float3(1, 0, 0) : float3(0, 1, 0))), y = cross(x, dir), n = x * cos(a) + y * sin(a);
        float4 q = float4(at + n * b.a.w, 1); Line o; o.p = w.view * q; o.round = dot(n, normalize(w.eye.xyz - q.xyz));
        o.t = t; o.along = t * distance(b.a.xyz, b.d.xyz); o.color = b.color; o.flow = float4(b.b.w, b.c.w, max(b.d.w, 1.), 0); o.tag = b.tag; return o;
    }
    fragment float4 tubeColor(Line i [[stage_in]], constant World &w [[buffer(1)]]) {
        float x = fract(i.along / i.flow.z - w.clock.w * (i.tag.y < 0 ? -1. : 1.) + i.flow.y), beat = i.flow.x > .001 ? smoothstep(.55, .92, x) * smoothstep(1., .94, x) : 0;
        float dark = w.look.x, body = .45 + .55 * saturate(i.round), power = beat * (.35 + .65 * saturate(i.flow.x));
        float3 c = i.color.rgb * body * mix(1., .75, dark); c = mix(c, dark > .5 ? min(i.color.rgb * 1.7 + .25, 1.) : i.color.rgb * .55, power); float a = max(i.color.a, power);
        int part = int(i.tag.x + .5), pick = int(w.pick.x + .5); if (pick > 0) { if (part == pick) { c = mix(c, dark > .5 ? float3(1) : float3(0), .25); a = 1; } else a *= 1 - .45 * w.pick.z; }
        if (i.tag.z > .5) a *= smoothstep(1., .72, i.t);   // a cable goes out of the picture softly
        return float4(c * a, a * (1 - power * dark * .4));
    }
    """
}
