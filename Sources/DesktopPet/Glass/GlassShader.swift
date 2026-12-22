// The glass's shader, in Metal Shading Language. It is kept as text and compiled when the glass is
// first drawn (see `GlassRenderer`): building it into the app takes a toolchain that Xcode does not
// install by default, while every Mac can compile it itself.
enum GlassShader {
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    // The body of the pet drawn as a piece of real glass: it shows the desktop behind it, bent the way
    // a thick lens bends it, and mirrors the room along its rim.
    //
    // Coordinates: the scene fills the window, its origin at the window's bottom-left, y up. A frame is
    // one cell of the sheets, 0…1 from its bottom-left. The backdrop is a picture of the screen, in
    // texture coordinates with their origin at its top-left.

    /// Everything the glass is drawn with for one frame. Distances are in points, colours 0…1.
    struct GlassUniforms {
        float2 spriteOrigin;    // The frame's bottom-left corner, in scene coordinates.
        float2 spriteAxisX;     // What one frame-width to the right comes to, in scene coordinates.
        float2 spriteAxisY;     // The same for one frame-height upwards.
        float2 halfScene;       // Half the scene's size: points become normalised coordinates.
        float2 backdropOrigin;  // Where that corner is on the backdrop, in its texture coordinates.
        float2 backdropStep;    // Texture coordinates covered by one point of scene, x and y.
        float4 frameRect;       // The pose's cell in the lens sheet: x, y, width, height, from its top-left.
        float4 tint;            // The glass's colour, and how strongly it takes it.
        float4 body;            // The body's middle in frame units (x, y), then its bottom and height there.
        float4 lighting;        // Where the light comes from (x, y), how bright the rim is, the frame's aspect.
        float4 optics;          // Strength, opacity, dispersion, and whether there is a backdrop to show.
        float4 field;           // For the window server's glass: x, how many points a full step of the
                                // displacement map moves the picture by. y: how milky the glass is.
                                // z: how much it glows over the dark.
    };

    struct GlassVertex {
        float4 position [[position]];
        float2 scene;   // Where the point is drawn, in scene coordinates.
        float2 cell;    // The same in frame units, from the frame's bottom-left.
        float2 rest;    // Where the point is in the artwork.
    };

    vertex GlassVertex glassVertex(uint index [[vertex_id]],
                                   const device float4 *grid [[buffer(0)]],
                                   constant GlassUniforms &u [[buffer(1)]]) {
        float4 node = grid[index];
        float2 scene = u.spriteOrigin + node.x * u.spriteAxisX + node.y * u.spriteAxisY;
        GlassVertex out;
        out.position = float4(scene / u.halfScene - 1.0, 0.0, 1.0);
        out.scene = scene;
        out.cell = node.xy;
        out.rest = node.zw;
        return out;
    }

    /// What the lens sheet says about one point of the body, worked out the same way for every way
    /// the glass is drawn.
    struct LensPoint {
        float cover;        // How much of the point the body covers.
        float thickness;    // How thick the glass is there: nothing at the rim, 1 well inside.
        float height;       // How far up the body the point is, 0 at its base, 1 at its top.
        float2 shift;       // Where the light seen there comes from, from the point, in frame units.
        float lit;          // How much the rim there faces the light.
        float band;         // How close to the rim, sharply.
        float line;         // The thin bright line right along the rim.
    };

    static LensPoint lensPoint(GlassVertex in, texture2d<float> lensSheet, sampler artwork,
                               constant GlassUniforms &u) {
        LensPoint p;
        float2 lensUV = u.frameRect.xy + float2(in.rest.x, 1.0 - in.rest.y) * u.frameRect.zw;
        float4 raw = lensSheet.sample(artwork, lensUV);
        // The sheet is premultiplied where the rim is only partly covered.
        p.cover = raw.a;
        float4 lens = raw / max(p.cover, 1.0 / 255.0);

        // How far in from the rim the point is, and so how thick the glass is there. The rim is
        // rounded, so that the glass starts from nothing at the edge.
        float inward = 1.0 - lens.b;
        p.thickness = inward * inward * (3.0 - 2.0 * inward);
        p.height = saturate((in.cell.y - u.body.z) / u.body.w);

        // The glass is a lens: what is seen comes from a little further towards the middle of the
        // body, so that the desktop looks magnified. Near the rim, where the glass thins out, the
        // picture is squeezed, and joins the desktop outside without a seam.
        p.shift = -(in.cell - u.body.xy) * (0.17 * p.thickness * u.optics.x);

        // Fresnel: seen at a grazing angle, glass mirrors the room, so its rim lights up. The sheet
        // says which way the glass thickens from the edge, which is in; the light comes from the
        // upper left. Where the glass has its full thickness none of this is felt.
        float2 towardsTheMiddle = float2(lens.r - 0.5, (lens.g - 0.5) * u.lighting.w);
        float2 outward = -towardsTheMiddle / max(length(towardsTheMiddle), 1e-4);
        p.lit = 0.5 + 0.5 * dot(outward, u.lighting.xy);
        p.band = lens.b * lens.b * lens.b;
        p.line = smoothstep(0.78, 1.0, lens.b);
        return p;
    }

    /// What the light takes from the glass on its way through: its colour, more where it is thick.
    static float3 passedThrough(LensPoint p, constant GlassUniforms &u) {
        return mix(float3(1.0), u.tint.rgb, u.tint.a * p.thickness * (1.1 - 0.4 * p.height));
    }

    /// How much of the glass's own colour shows over whatever is behind it. Only passing light on, it
    /// would look the same as any other over a dark desktop.
    static float wash(LensPoint p, constant GlassUniforms &u) {
        return u.field.y * (0.65 + 0.35 * p.thickness);
    }

    /// The glass's own light, which makes up for what is dark behind it: as much as is added here is
    /// held back of the light coming through, so that over white the two cancel out and nothing
    /// changes. In a fuller colour than the glass, or it would look like grey smoke over the dark.
    static float3 glow(LensPoint p, constant GlassUniforms &u) {
        float grey = dot(u.tint.rgb, float3(0.299, 0.587, 0.114));
        float3 full = saturate(grey + (u.tint.rgb - grey) * 1.5);
        float3 light = full * (u.field.z * (0.55 + 0.45 * p.thickness) * (1.12 - 0.24 * p.height));
        return min(light, passedThrough(p, u) * (1.0 - wash(p, u)));
    }

    /// A little shade on the side of the rim away from the light, over everything else.
    static float shade(LensPoint p) {
        return 1.0 - p.band * (1.0 - p.lit) * 0.14;
    }

    /// The light the rim mirrors.
    static float rimLight(LensPoint p, constant GlassUniforms &u) {
        return (p.band * 0.20 * p.lit * p.lit + p.line * (0.14 + 0.46 * p.lit)) * u.lighting.z;
    }

    fragment float4 glassFragment(GlassVertex in [[stage_in]],
                                  texture2d<float> lensSheet [[texture(0)]],
                                  texture2d<float> backdrop [[texture(1)]],
                                  sampler artwork [[sampler(0)]],
                                  sampler screen [[sampler(1)]],
                                  constant GlassUniforms &u [[buffer(1)]]) {
        LensPoint p = lensPoint(in, lensSheet, artwork, u);
        if (p.cover < 0.004) { discard_fragment(); }
        float cover = p.cover;
        float2 straight = u.backdropOrigin + in.scene * u.backdropStep;
        float2 uv = straight + (p.shift.x * u.spriteAxisX + p.shift.y * u.spriteAxisY) * u.backdropStep;

        float3 colour;
        if (u.optics.w > 0.5) {
            // Blue is bent a little more than red.
            float2 drift = (uv - straight) * (0.035 * u.optics.z);
            float3 light;
            light.r = backdrop.sample(screen, uv - drift).r;
            light.g = backdrop.sample(screen, uv).g;
            light.b = backdrop.sample(screen, uv + drift).b;
            // On its way through, the light takes the glass's colour: more so where the glass is thick.
            colour = light * passedThrough(p, u);
            float3 own = glow(p, u) / max(1.0 - wash(p, u), 1e-3);
            colour += own * (1.0 - light);
        } else {
            // Nothing to show of the screen: the glass on its own.
            colour = mix(u.tint.rgb, float3(1.0), 0.25 + 0.45 * p.height * p.thickness);
        }
        colour = mix(colour, u.tint.rgb, wash(p, u));
        colour += rimLight(p, u);
        colour *= shade(p);

        // Output is premultiplied, as the window is transparent.
        return float4(colour * cover, cover) * u.optics.y;
    }

    // The window server's glass (see `WindowServerGlassView`). The window server itself bends what is
    // behind the window, by a displacement map; nothing of the screen ever comes through here. These
    // draw that map, and the colour and the rim that lie over the bent picture.

    /// The displacement map: where each point is to show the picture from, as
    /// 0.5 + offset / field.x in red (to the right) and green (upwards), in the display's own colour
    /// numbers. 0.5 is "from right behind it", which is what everything outside the body is cleared to.
    fragment float4 glassDisplacement(GlassVertex in [[stage_in]],
                                      texture2d<float> lensSheet [[texture(0)]],
                                      sampler artwork [[sampler(0)]],
                                      constant GlassUniforms &u [[buffer(1)]]) {
        LensPoint p = lensPoint(in, lensSheet, artwork, u);
        if (p.cover < 0.004) { discard_fragment(); }
        // In scene points, y up, as the body is placed this frame. A fainter pet bends the light less,
        // rather than showing the picture twice over, bent and straight.
        float2 moved = p.shift.x * u.spriteAxisX + p.shift.y * u.spriteAxisY;
        float2 value = 0.5 + moved * (p.cover * u.optics.y / max(u.field.x, 1e-3));
        return float4(saturate(value), 1.0, 1.0);
    }

    /// What the bent picture is multiplied by: the glass's colour and shade. Premultiplied, so that
    /// a multiplying layer leaves alone what it does not cover. A fainter pet keeps more of its
    /// colour than of its bending: at half opacity the colour is still seven tenths there, as glass
    /// that is merely thinner would be, rather than washed out to grey.
    fragment float4 glassTint(GlassVertex in [[stage_in]],
                              texture2d<float> lensSheet [[texture(0)]],
                              sampler artwork [[sampler(0)]],
                              constant GlassUniforms &u [[buffer(1)]]) {
        LensPoint p = lensPoint(in, lensSheet, artwork, u);
        if (p.cover < 0.004) { discard_fragment(); }
        float3 colour = mix(float3(1.0), (passedThrough(p, u) * (1.0 - wash(p, u)) - glow(p, u)) * shade(p), sqrt(u.optics.y));
        return float4(colour * p.cover, p.cover);
    }

    /// The rim's light, added on top of the picture (shaded as the lens shades it).
    fragment float4 glassShine(GlassVertex in [[stage_in]],
                               texture2d<float> lensSheet [[texture(0)]],
                               sampler artwork [[sampler(0)]],
                               constant GlassUniforms &u [[buffer(1)]]) {
        LensPoint p = lensPoint(in, lensSheet, artwork, u);
        if (p.cover < 0.004) { discard_fragment(); }
        // The colour of its own stands in for what the layer below has held back for it.
        float3 light = saturate((rimLight(p, u) + u.tint.rgb * wash(p, u) + glow(p, u)) * shade(p) * p.cover * sqrt(u.optics.y));
        return float4(light, max(light.r, max(light.g, light.b)));
    }
"""#
}
