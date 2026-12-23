// The Stage's shaders: one step of the iPhone's compositor each. Every texture here has its bottom row first and colors
// multiplied by their alpha; places on the canvas are pixels with y down.
package cz.krechler.bombocut.engine

object StageShaders {
    /** A bitmap (top row first) turned the way frames are. */
    const val FLIP = """
        precision highp float;
        uniform sampler2D uTex;
        varying vec2 vUv;
        void main() { gl_FragColor = texture2D(uTex, vec2(vUv.x, 1.0 - vUv.y)); }"""

    const val FLIP_MASK = """
        precision highp float;
        uniform sampler2D uTex;
        varying vec2 vUv;
        void main() { gl_FragColor = vec4(texture2D(uTex, vec2(vUv.x, 1.0 - vUv.y)).r); }"""

    /** Moments of an open shutter drawn in one pass. */
    const val MAPS = 16

    /**
     * A picture's point under a canvas point through its map (canvas -> picture 0..1), its edge soft by a pixel. Shrunk the
     * way Core Image does it (measured): down to 0.45 plain bilinear, thin lines and small letters stay crisp; under that
     * the same from the picture halved as many times as it takes. A halved pixel is one sample between four, a quartered
     * one is four of them, from an eighth on a part of what it covers.
     */
    private const val ONE = """
        uniform vec2 uTexSize;
        uniform float uFine;     // the most it is halved: 2 once, 8 three times
        vec4 one(vec2 p, vec2 stp, vec3 r0, vec3 r1, vec3 r2) {
          vec3 q = r0 * p.x + r1 * p.y + r2;
          if (q.z <= 0.0) return vec4(0.0);
          vec2 uv = q.xy / q.z;
          vec3 qx = q + r0 * stp.x; vec3 qy = q + r1 * stp.y;
          vec2 dx = qx.xy / max(qx.z, 1e-6) - uv; vec2 dy = qy.xy / max(qy.z, 1e-6) - uv;
          vec2 len = sqrt(dx * dx + dy * dy) + 1e-9;
          vec2 cv = clamp(uv / len + 0.5, 0.0, 1.0) * clamp((1.0 - uv) / len + 0.5, 0.0, 1.0);
          float cov = cv.x * cv.y;
          if (cov <= 0.0) return vec4(0.0);
          float foot = max(length(dx * uTexSize), length(dy * uTexSize));
          vec2 e = 0.5 / uTexSize;
          float n = min(foot > 8.88 ? 8.0 : foot > 4.44 ? 4.0 : foot > 2.22 ? 2.0 : 1.0, uFine);
          if (n < 1.5) return texture2D(uTex, clamp(uv, e, 1.0 - e)) * cov;
          vec2 g = uv * uTexSize / n - 0.5;
          vec2 b = floor(g);
          vec2 f = g - b;
          vec4 acc = vec4(0.0);
          for (int i = 0; i < 4; i++) {
            vec2 c = vec2(mod(float(i), 2.0), floor(float(i) * 0.5));
            vec2 k = mix(1.0 - f, f, c);
            vec2 at = (b + c + 0.5) * n / uTexSize;
            if (n < 3.0) { acc += texture2D(uTex, clamp(at, e, 1.0 - e)) * k.x * k.y; continue; }
            vec4 four = vec4(0.0);
            for (int j = 0; j < 4; j++) {
              vec2 o = (vec2(mod(float(j), 2.0), floor(float(j) * 0.5)) - 0.5) * 0.5 * n / uTexSize;
              four += texture2D(uTex, clamp(at + o, e, 1.0 - e));
            }
            acc += four * 0.25 * k.x * k.y;
          }
          return acc * cov;
        }"""

    /** A picture on (a part of) the canvas; `uM`: 16 maps of 3 rows, averaged (an open shutter). */
    const val PLACE = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec4 uArea;      // the canvas part's left, top, width, height
        uniform vec2 uStep;      // canvas pixels per pixel drawn
        uniform float uN, uAlpha;
        uniform vec3 uM[48];
        varying vec2 vUv;""" + ONE + """
        void main() {
          vec2 p = uArea.xy + vec2(vUv.x, 1.0 - vUv.y) * uArea.zw;
          vec4 acc = vec4(0.0);
          for (int k = 0; k < 16; k++) {
            if (float(k) >= uN) break;
            acc += one(p, uStep, uM[3 * k], uM[3 * k + 1], uM[3 * k + 2]);
          }
          gl_FragColor = acc / uN * uAlpha;
        }"""

    /** The same for one map (nearly every frame). */
    const val PLACE1 = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec4 uArea;
        uniform vec2 uStep;
        uniform float uAlpha;
        uniform vec3 uA, uB, uC;
        varying vec2 vUv;""" + ONE + """
        void main() {
          vec2 p = uArea.xy + vec2(vUv.x, 1.0 - vUv.y) * uArea.zw;
          gl_FragColor = one(p, uStep, uA, uB, uC) * uAlpha;
        }"""

    /** `uTop` over the picture in a blend mode (BlendMode's order), see-through parts of both kept right. */
    const val OVER = """
        precision highp float;
        uniform sampler2D uTex, uTop;
        uniform int uMode;
        uniform float uAlpha;
        varying vec2 vUv;
        vec3 soft(vec3 b, vec3 s) {
          vec3 d = mix(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, step(b, vec3(0.25)));
          return mix(b + (2.0 * s - 1.0) * (d - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), step(s, vec3(0.5)));
        }
        void main() {
          vec4 under = texture2D(uTex, vUv);
          vec4 top = texture2D(uTop, vUv) * uAlpha;
          if (uMode == 0) { gl_FragColor = top + under * (1.0 - top.a); return; }
          if (top.a < 0.002) { gl_FragColor = under; return; }
          // measured: Core Image's modes start from colors cut at white, only Multiply keeps what is over it
          float white = uMode == 2 ? 64.0 : 1.0;
          vec3 s = clamp(top.rgb / top.a, 0.0, white);
          vec3 b = under.a > 0.002 ? clamp(under.rgb / under.a, 0.0, white) : vec3(0.0);
          vec3 c = s;
          if (uMode == 1) c = 1.0 - (1.0 - b) * (1.0 - s);
          else if (uMode == 2) c = b * s;
          else if (uMode == 3) c = mix(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, step(b, vec3(0.4999)));
          else if (uMode == 4) c = soft(b, s);
          else if (uMode == 5) c = min(vec3(1.0), b + s);
          else if (uMode == 6) c = max(b, s);
          else if (uMode == 7) c = min(b, s);
          else if (uMode == 8) c = abs(b - s);
          gl_FragColor = vec4(top.rgb * (1.0 - under.a) + under.rgb * (1.0 - top.a) + c * top.a * under.a, top.a + under.a * (1.0 - top.a));
        }"""

    /** The picture (times `uAlpha`) over one color. */
    const val ONTO = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec3 uBg;
        uniform float uAlpha;
        varying vec2 vUv;
        void main() { vec4 c = texture2D(uTex, vUv) * uAlpha; gl_FragColor = vec4(c.rgb + uBg * (1.0 - c.a), 1.0); }"""

    /** From the picture to `uB`, `uK` of the way. */
    const val MIX = """
        precision highp float;
        uniform sampler2D uTex, uB;
        uniform float uK;
        varying vec2 vUv;
        void main() { gl_FragColor = mix(texture2D(uTex, vUv), texture2D(uB, vUv), uK); }"""

    /** `uB` where the mask (its alpha) is, the picture elsewhere. */
    const val MASKED = """
        precision highp float;
        uniform sampler2D uTex, uB, uMask;
        varying vec2 vUv;
        void main() { gl_FragColor = mix(texture2D(uTex, vUv), texture2D(uB, vUv), clamp(texture2D(uMask, vUv).a, 0.0, 1.0)); }"""

    /** The picture kept only where the mask is (`uMatte`: the mask itself, white on black, instead). */
    const val CUT = """
        precision highp float;
        uniform sampler2D uTex, uMask;
        uniform float uMatte, uInvert;
        varying vec2 vUv;
        void main() {
          float m = clamp(texture2D(uMask, vUv).a, 0.0, 1.0);
          m = mix(m, 1.0 - m, uInvert);
          gl_FragColor = uMatte > 0.5 ? vec4(vec3(m), 1.0) : texture2D(uTex, vUv) * m;
        }"""

    const val STRAIGHT = """
        precision highp float;
        uniform sampler2D uTex;
        varying vec2 vUv;
        void main() { vec4 c = texture2D(uTex, vUv); gl_FragColor = vec4(c.a > 0.002 ? c.rgb / c.a : vec3(0.0), 1.0); }"""

    /** The background of a Mask: black and white, darker (iOS SubjectMasker.background). */
    const val BEHIND = """
        precision highp float;
        uniform sampler2D uTex;
        uniform float uSat, uDim;
        varying vec2 vUv;
        void main() {
          vec4 c = texture2D(uTex, vUv);
          c.rgb = mix(vec3(dot(c.rgb, vec3(0.2125, 0.7154, 0.0721))), c.rgb, uSat);
          if (uDim > 0.001) c.rgb = max((c.rgb - 0.6 * uDim - 0.5) * (1.0 - 0.3 * uDim) + 0.5, 0.0);
          if (uDim > 0.95) c.rgb = vec3(0.0);
          gl_FragColor = c;
        }"""

    /** Colors through a look table (blue slices side by side), straight colors, the shape kept. */
    const val GRADE = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec4 uR, uG, uB;
        varying vec2 vUv;
        void main() {
          vec4 src = texture2D(uTex, vUv);
          vec4 c = vec4(src.a > 0.0001 ? src.rgb / src.a : vec3(0.0), 1.0);
          gl_FragColor = vec4(max(vec3(dot(uR, c), dot(uG, c), dot(uB, c)), 0.0) * src.a, src.a);
        }"""

    private const val TABLE = """
        uniform sampler2D uTex, uLut;
        uniform vec4 uR, uG, uB;
        uniform float uN, uMix;
        varying vec2 vUv;
        vec3 slice(float b, vec3 c) {
          return texture2D(uLut, vec2((b * uN + c.r * (uN - 1.0) + 0.5) / (uN * uN), (c.g * (uN - 1.0) + 0.5) / uN)).rgb;
        }
        void main() {
          vec4 src = texture2D(uTex, vUv);
          vec4 q = vec4(src.a > 0.0001 ? src.rgb / src.a : vec3(0.0), 1.0);
          vec3 p = max(vec3(dot(uR, q), dot(uG, q), dot(uB, q)), 0.0);
          vec3 c = min(to709(p), 1.0);
          float bz = c.b * (uN - 1.0);
          float b0 = floor(bz);
          vec3 o = mix(slice(b0, c), slice(min(b0 + 1.0, uN - 1.0), c), bz - b0);
          gl_FragColor = vec4(mix(p, from709(o), uMix) * src.a, src.a);
        }"""
    /** The same, then a table of colors (a 3D table laid flat) at `uMix`. The table is one of Rec. 709 colors. */
    const val GRADE_TABLE = """
        precision highp float;
        vec3 to709(vec3 v) { return v; }
        vec3 from709(vec3 v) { return v; }""" + TABLE
    const val GRADE_TABLE_HDR = "precision highp float;" + Ink.TABLES + TABLE

    /** The picture over its shadow; `uShape`: the picture's shape on a bigger, softer canvas (its alpha). */
    const val SHADOW = """
        precision highp float;
        uniform sampler2D uTex, uShape;
        uniform vec4 uArea;       // the shape's part of the canvas
        uniform vec2 uSize, uOff;
        uniform vec4 uColor;
        varying vec2 vUv;
        void main() {
          vec4 c = texture2D(uTex, vUv);
          vec2 p = vec2(vUv.x, 1.0 - vUv.y) * uSize - uOff;
          vec2 q = (p - uArea.xy) / uArea.zw;
          float a = (q.x < 0.0 || q.y < 0.0 || q.x > 1.0 || q.y > 1.0) ? 0.0 : texture2D(uShape, vec2(q.x, 1.0 - q.y)).a * uColor.a;
          gl_FragColor = c + vec4(uColor.rgb, 1.0) * a * (1.0 - c.a);
        }"""

    /** The strongest alpha of each row (the picture is 256 wide). */
    const val ROWS = """
        precision highp float;
        uniform sampler2D uTex;
        varying vec2 vUv;
        void main() {
          float m = 0.0;
          for (int i = 0; i < 128; i++) m = max(m, texture2D(uTex, vec2((float(i) + 0.5) / 128.0, vUv.y)).a);
          gl_FragColor = vec4(m);
        }"""

    /** Contact Shadow alone: the picture's shape (through its map) flipped or laid back at the floor, black, softer and
     *  fainter the farther from the contact. */
    const val CONTACT = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec2 uSize;
        uniform vec4 uSpan;      // floor, top, tip (pixels, y down), opacity
        uniform vec4 uLay;       // kx, ky, keep at the far end, blur radius (px)
        uniform vec3 uA, uB, uC;
        varying vec2 vUv;""" + ONE + """
        float shape(vec2 p) {
          // height above the floor in the picture, from the height in the shadow
          float up = (uSpan.x - p.y) / uLay.y;
          if (up < 0.0 || up > uSpan.x - uSpan.y) return 0.0;
          return one(vec2(p.x - uLay.x * up, uSpan.x - up), vec2(1.0), uA, uB, uC).a;
        }
        void main() {
          vec2 p = vec2(vUv.x, 1.0 - vUv.y) * uSize;
          float t = clamp((p.y - uSpan.x) / (uSpan.z - uSpan.x), 0.0, 1.0);
          float r = uLay.w * mix(0.2133, 1.0, t);
          float a = 0.0;
          float lo = min(uSpan.x, uSpan.z) - r; float hi = max(uSpan.x, uSpan.z) + r;
          if (p.y < lo || p.y > hi) { gl_FragColor = vec4(0.0); return; }
          if (r < 0.6) a = shape(p);
          else {
            float ws = 0.0;
            for (int i = 0; i < 32; i++) {
              float fi = float(i) + 0.5;
              float rr = sqrt(fi / 32.0) * r;
              float ang = fi * 2.39996;
              float w = exp(-2.0 * rr * rr / (r * r));
              a += shape(p + vec2(cos(ang), sin(ang)) * rr) * w;
              ws += w;
            }
            a /= ws;
          }
          gl_FragColor = vec4(0.0, 0.0, 0.0, a * uSpan.w * mix(1.0, uLay.z, t));
        }"""

    /** A drawn area (rectangle or ellipse, turned, a soft edge) as a mask. */
    const val AREA = """
        precision highp float;
        uniform vec2 uSize;
        uniform vec4 uBox;       // middle x, y (y down), half width, half height
        uniform vec4 uHow;       // cos, sin of the turn, softness, ellipse
        uniform float uInvert;
        varying vec2 vUv;
        void main() {
          vec2 d = vec2(vUv.x, 1.0 - vUv.y) * uSize - uBox.xy;
          vec2 p = vec2(uHow.x * d.x + uHow.y * d.y, -uHow.y * d.x + uHow.x * d.y);
          float sd;
          if (uHow.w > 0.5) { vec2 h = max(uBox.zw, vec2(0.5)); sd = (length(p / h) - 1.0) * min(h.x, h.y); }
          else { vec2 q = abs(p) - uBox.zw; sd = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0); }
          float m = (uBox.z < 0.5 || uBox.w < 0.5) ? 0.0 : clamp(0.5 - sd / max(uHow.z, 1.0), 0.0, 1.0);
          if (uHow.w < 0.5 && uHow.z > 1.0) m = smoothstep(0.0, 1.0, m);
          gl_FragColor = vec4(mix(m, 1.0 - m, uInvert));
        }"""

    /** CIMotionBlur as measured: a Gaussian along the move, its radius the sigma. */
    const val SMEAR = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec2 uSigma;     // along the move, in the picture's own fractions
        varying vec2 vUv;
        void main() {
          vec4 acc = vec4(0.0); float ws = 0.0;
          for (int i = -32; i <= 32; i++) {
            float x = float(i) / 32.0 * 2.6;
            float w = exp(-0.5 * x * x);
            acc += texture2D(uTex, clamp(vUv + uSigma * x, 0.0, 1.0)) * w;
            ws += w;
          }
          gl_FragColor = acc / ws;
        }"""

    /** CIZoomBlur as measured: the mean of the picture on the way from here toward the middle, `uReach` of the way. */
    const val ZOOM_SMEAR = """
        precision highp float;
        uniform sampler2D uTex;
        uniform float uReach;
        varying vec2 vUv;
        void main() {
          vec4 acc = vec4(0.0);
          for (int i = 0; i < 64; i++) acc += texture2D(uTex, clamp(0.5 + (vUv - 0.5) * (1.0 - uReach * (float(i) + 0.5) / 64.0), 0.0, 1.0));
          gl_FragColor = acc / 64.0;
        }"""

    // MARK: Transition looks (CutStyleRenderer)

    /** Brighter by a power of two, then towards a color. */
    const val EXPOSE = """
        precision highp float;
        uniform sampler2D uTex, uGlow;
        uniform float uGain, uK, uGlowK;
        uniform vec3 uColor;
        varying vec2 vUv;
        void main() {
          vec4 c = texture2D(uTex, vUv);
          // Core Image bloom: the blurred picture where it is brighter (measured on a Mac)
          if (uGlowK > 0.0) c.rgb += max(texture2D(uGlow, vUv).rgb - c.rgb, 0.0) * uGlowK;
          gl_FragColor = vec4(mix(c.rgb * uGain, uColor, uK), 1.0);
        }"""

    /** Light leak: patches of light added up. */
    const val LEAK = """
        precision highp float;
        uniform vec2 uSize;
        uniform vec4 uP[6];      // middle x, y (y up), width, height
        uniform vec4 uC[6];
        varying vec2 vUv;
        void main() {
          vec2 p = vUv * uSize;
          vec3 l = vec3(0.0);
          for (int i = 0; i < 6; i++) {
            vec2 d = abs(p - uP[i].xy) - uP[i].zw * 0.5;
            if (uP[i].z > 0.0 && d.x < 0.0 && d.y < 0.0) l += uC[i].rgb;
          }
          gl_FragColor = vec4(l, 1.0);
        }"""

    const val SCREEN = """
        precision highp float;
        uniform sampler2D uTex, uB;
        uniform vec3 uWash;
        varying vec2 vUv;
        void main() {
          vec3 l = clamp(texture2D(uB, vUv).rgb * 2.0 + uWash, 0.0, 1.0);
          vec3 c = clamp(texture2D(uTex, vUv).rgb, 0.0, 1.0);
          gl_FragColor = vec4(1.0 - (1.0 - c) * (1.0 - l), 1.0);
        }"""

    /** Glitch: big blocks, rows of them jumping (some from the other clip), red and blue apart, a white flash. */
    const val GLITCH = """
        precision highp float;
        uniform sampler2D uTex, uB;
        uniform vec2 uSize;
        uniform float uBlock, uSplit, uWhite;
        uniform vec4 uR[12];     // y (y up), height, shift, 1: this clip, 2: the other one
        varying vec2 vUv;
        vec3 px(vec2 p, float other) {
          vec2 g = clamp((floor(p / uBlock) + 0.5) * uBlock, vec2(0.5), uSize - 0.5) / uSize;
          return other > 1.5 ? texture2D(uB, g).rgb : texture2D(uTex, g).rgb;
        }
        vec3 at(vec2 p) {
          p.x = clamp(p.x, 0.0, uSize.x - 0.5);
          // each row was cut from the picture with the rows before it already on: back through them
          for (int i = 0; i < 12; i++) {
            vec4 r = uR[11 - i];
            float x = p.x - r.z;
            if (r.w > 0.5 && p.y >= r.x && p.y < r.x + r.y && x >= 0.0 && x < uSize.x) {
              p.x = x;
              if (r.w > 1.5) return px(p, 2.0);
            }
          }
          return px(p, 1.0);
        }
        void main() {
          vec2 p = vUv * uSize;
          vec3 c = at(p);
          if (uSplit > 0.5) c = vec3(at(p - vec2(uSplit, 0.0)).r, c.g, at(p + vec2(uSplit, 0.0)).b);
          gl_FragColor = vec4(mix(c, vec3(1.0), uWhite), 1.0);
        }"""

    /** Flash Mask: the glowing silhouette (mask, and its blur) over a darker picture. */
    const val LIT = """
        precision highp float;
        uniform sampler2D uTex, uMask, uHalo;
        uniform float uDark, uLit, uGlowK;
        uniform vec3 uColor;
        varying vec2 vUv;
        void main() {
          vec3 base = texture2D(uTex, vUv).rgb * uDark;
          float m = clamp(texture2D(uMask, vUv).a, 0.0, 1.0);
          vec3 lit = min(base + uColor * texture2D(uHalo, vUv).a * uGlowK, vec3(1.0));
          gl_FragColor = vec4(mix(base, mix(lit, uColor, m), uLit), 1.0);
        }"""

    /** Inverted Frame: the negative (tinted), or only the red of the clip going out. */
    const val NEGATIVE = """
        precision highp float;
        uniform sampler2D uTex;
        uniform float uK, uTint, uRed;
        uniform vec3 uColor;
        varying vec2 vUv;
        void main() {
          vec3 c = clamp(texture2D(uTex, vUv).rgb, 0.0, 1.0);
          if (uRed > 0.5) { gl_FragColor = vec4(c.r, 0.0, 0.0, 1.0); return; }
          vec3 n = 1.0 - c;
          n = mix(n, n * uColor, uTint);
          gl_FragColor = vec4(mix(c, n, uK), 1.0);
        }"""

    /** Both clips of a transition, each moved, scaled (zoomed out: mirrored copies around it) and see-through its way, the
     *  one coming in on top, over the background; averaged over the moments of the open shutter. */
    const val BOTH = """
        precision highp float;
        uniform sampler2D uTex, uB;
        uniform vec4 uOut[16];   // dx, dy (canvas fractions, y down), scale, alpha
        uniform vec4 uIn[16];
        uniform float uN;
        uniform vec3 uBg;
        uniform vec2 uSize;
        varying vec2 vUv;
        vec4 posed(sampler2D t, vec4 p) {
          if (p.w <= 0.0) return vec4(0.0);
          vec2 q = (vec2(vUv.x, 1.0 - vUv.y) - 0.5 - p.xy) / max(p.z, 1e-4) + 0.5;
          vec2 e = 0.5 / uSize;
          float cov = 1.0;
          if (p.z < 0.999) {
            if (q.x < -1.0 || q.y < -1.0 || q.x > 2.0 || q.y > 2.0) return vec4(0.0);
            q = abs(q); q = 1.0 - abs(1.0 - q);
          } else {
            vec2 cv = clamp(q * uSize * p.z + 0.5, 0.0, 1.0) * clamp((1.0 - q) * uSize * p.z + 0.5, 0.0, 1.0);
            cov = cv.x * cv.y;
          }
          return texture2D(t, clamp(vec2(q.x, 1.0 - q.y), e, 1.0 - e)) * p.w * cov;
        }
        void main() {
          vec3 acc = vec3(0.0);
          for (int k = 0; k < 16; k++) {
            if (float(k) >= uN) break;
            vec4 o = posed(uTex, uOut[k]);
            vec4 i = posed(uB, uIn[k]);
            vec3 c = o.rgb + uBg * (1.0 - o.a);
            acc += i.rgb + c * (1.0 - i.a);
          }
          gl_FragColor = vec4(acc / uN, 1.0);
        }"""
}
