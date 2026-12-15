//  EffectUniforms.h
//  Shared struct between Swift and Metal. The same file is included by the
//  .metal shader (via __METAL_VERSION__) and exposed to Swift via the bridging
//  header, so the memory layout is guaranteed identical on both sides.

#ifndef EffectUniforms_h
#define EffectUniforms_h

#ifdef __METAL_VERSION__
    #define FX_FLOAT2 float2
    #define FX_FLOAT4 float4
    #define FX_INT    int
#else
    #include <simd/simd.h>
    #define FX_FLOAT2 simd_float2
    #define FX_FLOAT4 simd_float4
    #define FX_INT    int
#endif

typedef struct {
    FX_FLOAT2 resolution;   // output size in pixels
    float     time;         // seconds since start
    FX_INT    effect;       // shader effect id (see EffectKind.shaderID)

    FX_FLOAT4 p0;           // generic params, meaning is per-effect
    FX_FLOAT4 p1;
    FX_FLOAT4 p2;

    FX_FLOAT4 colorA;       // primary / background / dark
    FX_FLOAT4 colorB;       // secondary / ink / light

    FX_FLOAT2 srcSize;      // source texture size in pixels (for cover-fit)
    FX_INT    fillMode;     // 0 = fit, 1 = cover, 2 = stretch
    FX_INT    glyphCount;   // number of glyphs in the ascii atlas

    FX_FLOAT4 clock;        // local wall time: (hour 0–24 with fraction, minute 0–60 with fraction,
                            //                   second 0–60 with fraction, weekday 1=Sun…7)
    FX_FLOAT4 date;         // (year, month 1–12, day 1–31, day of year 1–366)

    // Live sky for Ocean Horizon's "Follow the Sun" mode (filled per frame by MetalRenderer
    // .liveSky; zero otherwise). Angles in radians, apparent (refracted) elevations.
    FX_FLOAT4 sun;          // (elevation, hour angle −π…π (0 = solar noon), rise→set half-arc 0…π, latitude)
    FX_FLOAT4 moon;         // (elevation, hour angle, rise→set half-arc, elongation 0…2π: < π waxing)
    FX_FLOAT4 sky;          // (local sidereal time, 1 = live values present, 0, 0)

    // Now Playing (scene 66; filled per frame by MetalRenderer.fillMusic, zero otherwise).
    // The artwork itself is texture slot 7 (musicArt, mipmapped), the previous track's
    // artwork slot 8 (musicArtPrev) while they cross-fade.
    FX_FLOAT4 musicPal0;    // artwork palette, display sRGB, brightest first; .a = 1 when present
    FX_FLOAT4 musicPal1;
    FX_FLOAT4 musicPal2;
    FX_FLOAT4 music;        // (has artwork 0/1, progress 0–1 or −1 = unknown, playing 0/1,
                            //  seconds since the artwork changed — cross-fade clock)
    FX_FLOAT4 musicRect;    // where the foreground draws the artwork, in uv (x, y from the top, w, h)

    // Weather for Ocean Horizon / Shallows (filled per frame by WeatherLink, Shared/Weather;
    // zero otherwise). See WeatherMix.swift and Shared/Weather/Weather_funcs.h.
    FX_FLOAT4 weather;      // (cloud cover 0–1, precipitation 0–1, snow share 0–1, wind m/s)
    FX_FLOAT4 weather2;     // (gusts m/s, fog 0–1 = visibility 20 km … 150 m (log), storm 0–1,
                            //  1 = weather differs from the scene's own clear sky)
    FX_FLOAT4 weather3;     // (cloud clock offset s (wind drift), lightning on 0/1, 0, 0)
    // Per-scene data the CPU works out once a frame, where every pixel would otherwise derive
    // the same values (Zen Garden: the rake cart and the head of its track — SandGarden.Cache
    // .prepare in Studio2.swift, called from MetalRenderer.encodePasses). Zero for scenes that
    // don't use it.
    FX_FLOAT4 scene[16];
    // (x: 1 = a still — a one-off frame: a thumbnail, a preview, the gallery — whose clock
    //  shows the minute it was asked for, settled, not the first frame of the changeover
    //  that starts on the minute (Clocks_funcs.h clocks_time); 0 for live frames. y, z, w: 0.)
    FX_FLOAT4 still;
} FXUniforms;

// Spanning one picture across several displays (#5, Shared/SpanGeometry.swift): which part of the
// big picture a pass draws. Bound at buffer(1) of every fragment function that draws by effect id
// (and the weather / veil functions); MetalRenderer.SpanPass makes it. Not spanning: all zero but
// srcMap = (1, 1, 0, 0), and every function draws exactly what it drew before.
typedef struct {
    FX_FLOAT4 frame;        // (origin x, y, extent x, y), drawable pixels: the picture's uv of a fragment
                            //  is (position + origin) / extent. extent.x 0 = not spanning (uv = in.uv).
    FX_FLOAT4 srcMap;       // slot 0 (the previous pass) is sampled at uv * srcMap.xy + srcMap.zw:
                            //  an intermediate texture covers only this display's part (plus an apron)
    FX_FLOAT4 info;         // (spanning 0/1, music falloff 0/1, slot 0's size in drawable pixels w, h)
    FX_FLOAT4 music;        // the span's music display in picture uv (x, y from the top, w, h); w 0 = none
    FX_FLOAT4 flags;        // (letterbox 0/1 — fit mode: the renderer clears outside the picture and
                            //  scissors the last pass to it; music fill 0/1 — music placement's
                            //  backdrop, fx_music_span without the falloff; 0, 0)
} FXSpan;

#endif /* EffectUniforms_h */
