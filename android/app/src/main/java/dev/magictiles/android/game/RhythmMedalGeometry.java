package dev.magictiles.android.game;

/** App-owned source paths: Swift CrownMark and GoldenMedalRail.medal.
 * This geometry has no player state, rank, physics, or FX timing. */
final class RhythmMedalGeometry {
    static final int OUTLINE_CROWN = 0;
    static final int RAIL_CROWN = 1;
    static final int RAIL_STAR = 2;

    private static final float[] OUTLINE = {
        .06f,.12f, .31f,.43f, .50f,.02f, .69f,.43f, .94f,.12f, .79f,.78f, .21f,.78f
    };
    private static final float[] RAIL = {
        -16,-12, -7,-4, 0,-16, 7,-4, 16,-12, 11,12, -11,12
    };
    private static final float[] STAR = {
        0,-16, 5,-5, 16,-4, 8,3, 10,15, 0,9, -10,15, -8,3, -16,-4, -5,-5
    };

    private RhythmMedalGeometry() {}

    private static float[] points(int glyph) {
        switch (glyph) {
            case OUTLINE_CROWN: return OUTLINE;
            case RAIL_CROWN: return RAIL;
            case RAIL_STAR: return STAR;
            default: throw new IllegalArgumentException("Unknown medal path");
        }
    }

    static int corners(int glyph) { return points(glyph).length / 2; }
    static float x(int glyph,int i) { return points(glyph)[2*i]; }
    static float y(int glyph,int i) { return points(glyph)[2*i+1]; }
    static float baseLeft(int glyph) { return glyph == OUTLINE_CROWN ? .21f : -11f; }
    static float baseRight(int glyph) { return glyph == OUTLINE_CROWN ? .79f : 11f; }
    static float baseY(int glyph) { return glyph == OUTLINE_CROWN ? .91f : 16f; }

    static float outlineWidth(float side) { return Math.max(1.3f, side*.075f); }
    static int visibleCount(int n) { return Math.max(0, Math.min(3,n)); }
    static boolean visibleEarned(int slot,int stars,int crowns) {
        return slot >= 0 && slot < 6
            && (slot < 3 ? slot < visibleCount(stars) : slot - 3 < visibleCount(crowns));
    }
}
