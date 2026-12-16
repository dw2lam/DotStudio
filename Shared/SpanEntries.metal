//  SpanEntries.metal — a span's copies of the entry points (#5): one picture across several
//  displays, each display drawing only its part (MetalRenderer.span, SpanGeometry.swift).
//
//  The copies take FXSpan at buffer(1) and work in the PICTURE's uv (fx_spanUV: from the pixel
//  position, so a part is the same pixels as cutting one render of the whole picture), with slot 0
//  read through FXSrc (an intermediate pass's texture holds only this display's part plus an
//  apron). A unit of its own, so the single-display functions in Shaders.metal / SceneEntries.metal
//  / Weather.metal compile exactly as before (byte-identical frames: the compiler's inlining is
//  per unit). MetalRenderer binds fx_<name>_span in place of fx_<name> while spanning:
//    • fx_scene_<id>_span — every id SceneEntries.metal has (keep the lists the same);
//    • the weather copies (Weather_fragment.h with WX_SPAN): fx_ocean_span, fx_wx_meadow_2_span, …;
//    • fx_music_span — Now Playing (66) with the falloff from the span's music display;
//    • fx_veil_span — Full Screen music's veil composite in the picture's space.
//  No über-shader copy: a pass without its span function draws per display (see spanSupport).

#pragma clang diagnostic ignored "-Wunused-variable"   // (each entry re-reads every case)
#define DOTSTUDIO_SCENE_UNIT 1
#include "Shaders.metal"

#define FX_SPAN 1
#define FX_SCENE_ID 0
#include "FXScene_entry.h"
#define FX_SCENE_ID 1
#include "FXScene_entry.h"
#define FX_SCENE_ID 2
#include "FXScene_entry.h"
#define FX_SCENE_ID 3
#include "FXScene_entry.h"
#define FX_SCENE_ID 4
#include "FXScene_entry.h"
#define FX_SCENE_ID 5
#include "FXScene_entry.h"
#define FX_SCENE_ID 6
#include "FXScene_entry.h"
#define FX_SCENE_ID 7
#include "FXScene_entry.h"
#define FX_SCENE_ID 8
#include "FXScene_entry.h"
#define FX_SCENE_ID 9
#include "FXScene_entry.h"
#define FX_SCENE_ID 10
#include "FXScene_entry.h"
#define FX_SCENE_ID 11
#include "FXScene_entry.h"
#define FX_SCENE_ID 12
#include "FXScene_entry.h"
#define FX_SCENE_ID 13
#include "FXScene_entry.h"
#define FX_SCENE_ID 14
#include "FXScene_entry.h"
#define FX_SCENE_ID 15
#include "FXScene_entry.h"
#define FX_SCENE_ID 16
#include "FXScene_entry.h"
#define FX_SCENE_ID 17
#include "FXScene_entry.h"
#define FX_SCENE_ID 18
#include "FXScene_entry.h"
#define FX_SCENE_ID 19
#include "FXScene_entry.h"
#define FX_SCENE_ID 20
#include "FXScene_entry.h"
#define FX_SCENE_ID 21
#include "FXScene_entry.h"
#define FX_SCENE_ID 22
#include "FXScene_entry.h"
#define FX_SCENE_ID 23
#include "FXScene_entry.h"
#define FX_SCENE_ID 24
#include "FXScene_entry.h"
#define FX_SCENE_ID 25
#include "FXScene_entry.h"
#define FX_SCENE_ID 26
#include "FXScene_entry.h"
#define FX_SCENE_ID 27
#include "FXScene_entry.h"
#define FX_SCENE_ID 28
#include "FXScene_entry.h"
#define FX_SCENE_ID 29
#include "FXScene_entry.h"
#define FX_SCENE_ID 30
#include "FXScene_entry.h"
#define FX_SCENE_ID 31
#include "FXScene_entry.h"
#define FX_SCENE_ID 32
#include "FXScene_entry.h"
#define FX_SCENE_ID 33
#include "FXScene_entry.h"
#define FX_SCENE_ID 34
#include "FXScene_entry.h"
#define FX_SCENE_ID 35
#include "FXScene_entry.h"
#define FX_SCENE_ID 36
#include "FXScene_entry.h"
#define FX_SCENE_ID 37
#include "FXScene_entry.h"
#define FX_SCENE_ID 38
#include "FXScene_entry.h"
#define FX_SCENE_ID 39
#include "FXScene_entry.h"
#define FX_SCENE_ID 40
#include "FXScene_entry.h"
#define FX_SCENE_ID 41
#include "FXScene_entry.h"
#define FX_SCENE_ID 42
#include "FXScene_entry.h"
#define FX_SCENE_ID 43
#include "FXScene_entry.h"
#define FX_SCENE_ID 44
#include "FXScene_entry.h"
#define FX_SCENE_ID 45
#include "FXScene_entry.h"
#define FX_SCENE_ID 46
#include "FXScene_entry.h"
#define FX_SCENE_ID 47
#include "FXScene_entry.h"
#define FX_SCENE_ID 48
#include "FXScene_entry.h"
#define FX_SCENE_ID 49
#include "FXScene_entry.h"
#define FX_SCENE_ID 50
#include "FXScene_entry.h"
#define FX_SCENE_ID 51
#include "FXScene_entry.h"
#define FX_SCENE_ID 52
#include "FXScene_entry.h"
#define FX_SCENE_ID 53
#include "FXScene_entry.h"
#define FX_SCENE_ID 54
#include "FXScene_entry.h"
#define FX_SCENE_ID 55
#include "FXScene_entry.h"
#define FX_SCENE_ID 56
#include "FXScene_entry.h"
#define FX_SCENE_ID 57
#include "FXScene_entry.h"
#define FX_SCENE_ID 58
#include "FXScene_entry.h"
#define FX_SCENE_ID 60
#include "FXScene_entry.h"
#define FX_SCENE_ID 61
#include "FXScene_entry.h"
#define FX_SCENE_ID 62
#include "FXScene_entry.h"
#define FX_SCENE_ID 63
#include "FXScene_entry.h"
#define FX_SCENE_ID 64
#include "FXScene_entry.h"
#define FX_SCENE_ID 65
#include "FXScene_entry.h"
#define FX_SCENE_ID 66
#include "FXScene_entry.h"
#define FX_SCENE_ID 68
#include "FXScene_entry.h"
#define FX_SCENE_ID 69
#include "FXScene_entry.h"
#define FX_SCENE_ID 70
#include "FXScene_entry.h"
#define FX_SCENE_ID 71
#include "FXScene_entry.h"
#define FX_SCENE_ID 72
#include "FXScene_entry.h"
#define FX_SCENE_ID 74
#include "FXScene_entry.h"
#define FX_SCENE_ID 75
#include "FXScene_entry.h"
#define FX_SCENE_ID 76
#include "FXScene_entry.h"
#define FX_SCENE_ID 77
#include "FXScene_entry.h"
#define FX_SCENE_ID 79
#include "FXScene_entry.h"
#define FX_SCENE_ID 80
#include "FXScene_entry.h"
#define FX_SCENE_ID 81
#include "FXScene_entry.h"
#define FX_SCENE_ID 90
#include "FXScene_entry.h"

// The weather scenes' copies (Ocean Horizon, Shallows, Meadow).
#define WX_SPAN 1
#define WX_SCAT2(a, b) a##b
#define WX_SCAT(a, b) WX_SCAT2(a, b)
#define WX_FN(name) WX_SCAT(name, _span)
#define WX_PARAMS VOut in [[stage_in]], constant FXUniforms& u [[buffer(0)]], constant FXSpan& fxSpan [[buffer(1)]]
#define WX_UV fx_spanUV(in.pos, fxSpan)
#include "Weather/Weather_fragment.h"

// ---------------------------------------------------------------- Now Playing (66) on a span
//
// Bound in place of fx_scene_66_span when the span has a music display (FXSpan.music, info.y):
// Scene 66 across a span group (#5): MetalRenderer binds this in place of fx_scene_66 for a span
// with a music display (FXSpan.music) — a function of its own so the single-display scene is
// compiled exactly as before. The background covers the whole picture, strongest on the music
// display and fading toward the field colour across the others (fx_musicFalloff, continuous
// across seams); Cover keeps its sharp artwork on the music display (musicSpanBackground).
fragment float4 fx_music_span(VOut in [[stage_in]],
                              constant FXUniforms& u [[buffer(0)]],
                              constant FXSpan& fxSpan [[buffer(1)]],
                              texture2d<float> musicArt  [[texture(7)]],
                              texture2d<float> musicArtPrev [[texture(8)]],
                              sampler samp [[sampler(0)]])
{
    float2 uv = fx_spanUV(in.pos, fxSpan);
    float2 res = u.resolution;
    float2 px = uv * res;
    float t = u.time;
    int layout = int(u.p0.x + 0.5), bg = int(u.p0.y + 0.5);
    float tm = t * u.p0.z;
    float flags = u.music.x;
    bool hasArt = fmod(flags, 2.0) >= 0.5;
    bool hasPrev = flags >= 1.5;
    float3 vivid = u.musicPal0.a > 0.5 ? u.musicPal0.rgb : u.colorB.rgb;
    float3 mean  = u.musicPal1.a > 0.5 ? u.musicPal1.rgb : mix(u.colorA.rgb, u.colorB.rgb, 0.45);
    float3 deep  = u.musicPal2.a > 0.5 ? u.musicPal2.rgb : u.colorA.rgb;
    float4 music = fxSpan.music.z > 0.0 ? fxSpan.music : float4(0.0, 0.0, 1.0, 1.0);
    float3 col = musicSpanBackground(musicArt, hasArt, samp, uv, res, tm, layout, bg, u.musicRect,
                                     music, vivid, mean, deep, u.colorA.rgb, u.colorB.rgb);
    float fade = smoothstep(0.0, 1.6, u.music.w);
    if (fade < 1.0) {
        float3 old = musicSpanBackground(musicArtPrev, hasPrev, samp, uv, res, tm, layout, bg, u.musicRect,
                                         music, vivid, mean, deep, u.colorA.rgb, u.colorB.rgb);
        col = mix(old, col, fade);
    }
    float3 field = srgbToLinear(mix(float3(0.028, 0.028, 0.034), deep, 0.30)) * 0.55;
    // (flags.y: music placement's backdrop on the other displays — Settings › Displays — fills
    //  the whole desk, no falloff; a span group's Full Screen music fades out from its display)
    float f = fxSpan.flags.y > 0.5 ? 1.0 : fx_musicFalloff(uv, res, music);
    // (Cover: the music display shows its cover exactly as on its own — the falloff starts at its edges)
    float2 luv = (uv - music.xy) / max(music.zw, float2(1e-6));
    if (layout == 2 && all(luv >= float2(-1e-4)) && all(luv <= float2(1.0 + 1e-4))) f = 1.0;
    col = linearToSrgb(mix(field, srgbToLinear(col), f));
    col += filmGrain(px, t) * 0.011 + bandDither(px);
    return float4(saturate(col), 1.0);
}


// ---------------------------------------------------------------- music veil on a span

// The veil's composite on a span (fx_veil's, Shaders.metal). src = blur level ⌊b⌋ (p1.x = 1: the sharp frame), next = level ⌊b⌋ + 1;
// p0 = (amount, blend toward the next level, Album Art present, —); art = the Album Art.
fragment float4 fx_veil_span(VOut in [[stage_in]],
                        constant FXUniforms& u [[buffer(0)]],
                        constant FXSpan& fxSpan [[buffer(1)]],
                        texture2d<float> src  [[texture(0)]],
                        texture2d<float> next [[texture(5)]],
                        texture2d<float> art  [[texture(8)]],
                        sampler samp [[sampler(0)]])
{
    float2 uv = in.uv;
    float2 res = u.resolution;
    float a = u.p0.x;
    float3 c = (u.p1.x > 0.5) ? src.sample(samp, uv).rgb : musicBicubic(src, samp, uv, 0u);
    if (u.p0.y > 0.0) c = mix(c, musicBicubic(next, samp, uv, 0u), u.p0.y);
    // Dim in (≈) linear light with a soft highlight compression: a dark scene keeps ~55 % of
    // its light, a white one lands near L 0.15, so white type keeps ≥ 5:1 over any style.
    float3 lin = c * c;                                       // gamma 2: cheap at 5K
    float Y = dot(lin, float3(0.2126, 0.7152, 0.0722));
    float k = mix(1.0, 0.55 / (1.0 + 2.6 * Y), a);
    // A gentle vignette holds the eye in the middle.
    // The vignette is the whole picture's, and the veil darkens with distance from the span's music
    // display; the textures stay this display's own (sampled at uv).
    float2 puv = fx_spanUV(in.pos, fxSpan);
    float2 pres = fxSpan.frame.zw;
    float2 q = (puv - 0.5) * float2(pres.x / pres.y, 1.0);
    k *= 1.0 - a * 0.34 * smoothstep(0.30, 1.25, length(q * float2(0.85, 1.0)));
    // (music placement's backdrop fills the desk — flags.y — so no falloff there, as fx_music_span)
    if (fxSpan.info.y > 0.5 && fxSpan.flags.y < 0.5) k *= mix(1.0, mix(0.22, 1.0, fx_musicFalloff(puv, pres, fxSpan.music)), a);
    float3 col = c * sqrt(k);                                 // = sqrt(lin · k)
    if (u.p0.z > 0.5) col = mix(col, art.sample(samp, uv).rgb, a);
    return float4(col + bandDither(in.pos.xy), 1.0);
}
