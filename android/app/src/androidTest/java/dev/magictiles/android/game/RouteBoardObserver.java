package dev.magictiles.android.game;

import java.util.List;

/** Pure contract for the test driver: exact, visible, unique, same-app interaction targets. */
final class RouteBoardObserver {
    static boolean textIs(String actual, String expected, boolean merged) {
        return actual.equals(expected) || (merged && actual.startsWith(expected + ", "));
    }

    static final class Node {
        final String text, description;
        final boolean enabled, selected;
        final float x, y;

        private Node(String text, String description, boolean enabled, boolean selected,
                     int left, int top, int right, int bottom) {
            this.text = text;
            this.description = description;
            this.enabled = enabled;
            this.selected = selected;
            this.x = ((long) left + right) * 0.5f;
            this.y = ((long) top + bottom) * 0.5f;
        }

        boolean textIs(String label, boolean merged) {
            return RouteBoardObserver.textIs(text, label, merged);
        }
    }

    static Node node(String expectedPackage, String actualPackage, boolean shown, String text, String description,
                     boolean enabled, boolean selected, int left, int top, int right, int bottom) {
        if (!expectedPackage.equals(actualPackage) || !shown || right <= left || bottom <= top
                || left < 0 || top < 0) return null;
        return new Node(text, description, enabled, selected, left, top, right, bottom);
    }

    static Node target(List<Node> candidates, String label, boolean byDescription, boolean merged, boolean requireEnabled) {
        Node unique = null;
        for (Node node : candidates) {
            boolean matches = byDescription ? node.description.equals(label) : node.textIs(label, merged);
            if (!matches || (requireEnabled && !node.enabled)) continue;
            if (unique != null) return null;
            unique = node;
        }
        return unique;
    }

    private RouteBoardObserver() {}
}
