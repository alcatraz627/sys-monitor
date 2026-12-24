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
        // Two centres, then four rings. Face and wall vertices need different normals.
        int ring = (int(v) - 2) / around;
        float2 n;
        float2 p = v < 2 ? float2(0) : rim((int(v) - 2) % around, s, h.xz, r, n);
        float y = (v < 2 ? v == 0 : ring % 2 == 0) ? 1 : -1;
        float3 q = float3(p.x, y * h.y, p.y);
        float3 up = ring < 2 ? float3(0, y, 0) : float3(n.x, 0, n.y);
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
            float angle = atan2(p.x, -p.y);
            float t = angle * (i.more.z < .5 ? 1 : -1) + l * 1.28 - turn;
            float f = fract(t * 13 / (2 * M_PI_F));
            float blade = smoothstep(.06, .18, f) * (1 - smoothstep(.85, .95, f));
            float3 alloy = mix(float3(.28,.40,.53), float3(.73,.85,.97), dark);
            float gloss = .5 + .5 * cos(2 * angle + 1);
            c = alloy * (.15 + blade * (.15 + .60 * f + .22 * gloss));
            c += line(f - .81, wide) * .26;
            if (l < .31) c = alloy * (.38 + gloss * .46 + .06 * sin(140 * l));
            if (l < .09 || l > .865) c = alloy * .22;
            float arc = smoothstep(.88,.90,l) * (1 - smoothstep(.95,.97,l));
            float fraction = fract(angle / (2 * M_PI_F) + 1);
            if (fraction < i.more.x) c = mix(c, mix(float3(.04,.49,.72), float3(.45,.94,1), dark), arc);
            edge = max(max(line((l-.31)*R,wide*2),line((l-.09)*R,wide)),line(d,wide*2));
            a = 1;
        } else if (kind == 2 && i.n.y > 0.5) {             // the display, warm where its sensors are
            float2 s = p / h * .5 + .5, at = float2(s.x * 5 - .5, s.y * 3 - .5); int2 lo = int2(floor(at)); float2 f = smoothstep(0., 1., at - float2(lo));
            float v[4]; float weight[4] = { (1 - f.x) * (1 - f.y), f.x * (1 - f.y), (1 - f.x) * f.y, f.x * f.y }; float sum = 0, whole = 0;
            for (int k = 0; k < 4; k++) { int x = clamp(lo.x + k % 2, 0, 4), y = clamp(lo.y + k / 2, 0, 2); v[k] = grid[y * 5 + x]; if (v[k] >= 0) { sum += v[k] * weight[k]; whole += weight[k]; } }
            float2 cell = s * float2(5, 3), delta = fract(cell) - .5;
            int here = clamp(int(cell.y), 0, 2) * 5 + clamp(int(cell.x), 0, 4);
            bool blank = grid[here] < 0 && length(delta) < .45;
            float t = whole > 0 && !blank ? sum / whole : -1;
            float bands = line(fract(t * 10) - .5, wide) * smoothstep(.0002, .0012, fwidth(t));
            float3 ink = mix(float3(.04,.18,.27),float3(.65,.93,1.),dark);
            float3 base = mix(float3(.84,.92,.98),float3(.04,.12,.20),dark);
            c = mix(base, heat(max(t,0.)), (.50 + .40 * saturate(t)));
            c = mix(c,ink,bands*.53);
            if (t < 0) c = mix(base,ink,.14 * step(.6,fract((p.x + p.y)/4)));
            c += .065 * smoothstep(.79, .95, cos(4 * s.x - 2 * s.y + .2));
            a = t < 0 ? .45 : .88;
            if (int(w.pick.x + .5) == int(i.tag.x + .5) && w.pick.x > .5 && w.pick.y >= 0 && here != int(w.pick.y + .5)) a *= .60;
            float radius = length(delta * float2(60.48,65.47));
            if (t >= 0 && i.more.x >= 0) {
                float hot = abs(i.more.x - float(here)) < .5 ? 1 : 0;
                float ring = line(radius - (1.6 + 4.3 * hot), wide * (1.2 + hot));
                c = mix(c, mix(ink, float3(1),hot), ring*(.6 + .4*hot));
                if (hot > 0 && radius < 2) c = float3(.2,.09,.04);
            }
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
        // Die floorplans are engraved into the top face. Fade out features below pixel size.
        if (top && (kind == 6 || kind == 7)) {
            float2 uv = .5 + .5 * p / h;
            float detail = 1 - smoothstep(.016,.058,max(fwidth(uv.x), fwidth(uv.y)));
            float2 inset = abs(uv - .5);
            float margin = max(inset.x,inset.y);
            float3 silicon = c;
            float bar = step(.40,margin) * step(margin,.445);
            float2 lanes = fract(uv * (kind == 6 ? float2(6,12) : float2(12,6)));
            float etch = step(.30,lanes.x)*step(.16,lanes.y);
            float metal = .58 + .43 * etch;
            if (kind == 6) {
                if (uv.x < .36) metal = .18 + .5 * step(.32,lanes.y);
                if (uv.y > .68) metal = .32 + .70 * step(.24,fract(uv.x*14));
                if (abs(uv.x-.38)<.025 || abs(uv.y-.66)<.025) metal = .17;
            } else {
                if (uv.x > .61 && uv.y < .54) metal = .22;
                if (uv.y > .68) metal = .32 + .58 * step(.3,fract(uv.y*16));
            }
            c = mix(c, silicon * metal + .025, detail * step(margin,.40));
            c = mix(c,silicon * 1.27 + .10,bar);
            c *= 1 + .20 * (uv.x-uv.y);
        }
        if (top && kind == 8) {
            if (i.more.x > 1.5) {
                float diamond = abs(p.x/h.x)+abs(p.y/h.y);
                c = mix(c,float3(1),1 - smoothstep(.50,.68,diamond));
            } else if (i.more.x == 0) c *= .6 + .4 * step(.5,fract((p.x+p.y)*2));
            else if (i.more.x < 0) { a = .12 + edge * .7; c = i.color.rgb; }
        }
        if (top && kind == 10) {
            float2 uv = .5 + .5 * p / h;
            float3 foil = mix(float3(.59,.67,.76),float3(.13,.19,.27),dark);
            float seam = line(d+1.45, wide*1.5);
            float ribs = smoothstep(.67,1.,cos(p.y*1.6)) * (1-smoothstep(.55,1.6,fwidth(p.y)));
            float sheen = .50+.50*cos(uv.x*6.28-uv.y*1.4);
            float3 gold = c;
            c = foil * (.78 + .30*sheen + .12*ribs);
            if (d < -2 && 1 - uv.y < i.more.x) c = mix(c,gold,.14);
            if (d < -2 && d > -4 && p.x < 0 && abs(p.y) < h.y - 3) {
                float t = .5 - .5*p.y/(h.y-3);
                c = t < i.more.x ? gold : foil*.46;
            }
            c = mix(c,foil*.45,seam);
        }
        if (top && kind == 11) {
            float2 uv = p / h;
            if (abs(uv.y) < .7 && abs(uv.x) < .72) {
                c *= .32;
                if (abs(uv.x) > .22 && step(.44,fract(uv.y * 6)) > .5)
                    c = mix(float3(.62,.48,.25),float3(.99,.79,.37),i.more.x);
            }
            if (abs(uv.x + i.more.z*.83)<.07 && abs(uv.y) < .50) c *= .38;
        }
        if (top && kind == 12) {
            float2 m = abs(p / h);
            float pins = step(.3,fract(p.x*.85));
            c *= .68 + .19 * (1 - m.y);
            if (max(m.x,m.y) > .85) c *= .60;
            if (m.x < .18 && p.y < -h.y*.43) c = mix(c,float3(.85,.51,.23),.33 + .40*pins);
            if (m.x < .63 && abs(p.y - 9.) < 6) {
                c *= .45;
                if (abs(p.y-9.) < 4 && m.x < .57) c += .11 + .035*pins;
            }
        }
        if (top && kind == 13 && min(abs(p.x),abs(p.y)) < .25 && length(p)<1.2) c *= .3;
        if (kind == 9) {                                   // glass: nothing but its edges
            float body = .035 + .22 * skim; a = max(edge * i.more.w, body) * i.color.a; return float4(c * a, a * mix(1., .55, dark)) * (i.tag.w > .5 ? w.look.y : 1.) * (i.tag.z > .5 ? w.look.w : 1.);
        }
        c = c * shade * (1 + glow * dark * .22) + c * skim * .25;
        c = mix(c, dark > .5 ? c * 1.25 + .22 : c * .45, edge * i.more.w); a = max(a, edge * i.more.w * .95);
        int part = int(i.tag.x + .5), pick = int(w.pick.x + .5);
        if (pick > 0) {
            bool mine = part == pick && (w.pick.y < -.5 || abs(i.tag.y - w.pick.y) < .5);
            if (mine) { c = mix(c, dark > .5 ? float3(1) : float3(0), edge * (w.pick.y < -.5 ? .45 : .9)); a = max(a, edge); add = glow * .15; } else { float k = 1 - .44 * w.pick.z; c = mix(float3(dot(c, float3(.33))) * .6, c, k); a *= mix(.55, 1., k); }
        }
        if (i.tag.w > .5) a *= w.look.y;
        if (i.tag.z > .5) a *= w.look.w;
        return float4(c * a, saturate(a - add * dark));
    }

    struct Line { float4 p [[position]]; float along, round, t; float4 color [[flat]]; float4 flow [[flat]]; float4 tag [[flat]]; };
    vertex Line tube(uint v [[vertex_id]], uint i [[instance_id]], constant Tube *all [[buffer(0)]], constant World &w [[buffer(1)]], constant int &steps [[buffer(2)]]) {
        Tube b = all[i];
        float t = float(v / 6) / float(steps), u = 1 - t, a = float(v % 6) / 6 * 2 * M_PI_F;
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
