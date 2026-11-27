// SPDX-License-Identifier: MIT
//
// Colors of the popup ("A dark" design): a dark ground tinted with the colors of the
// current artwork. Music Assistant sends a palette derived from the cover with the
// current media (`current_media.palette`); without one, a neutral warm scheme is used.
import QtQuick

QtObject {
    id: style

    // the current media (player.current_media) or null
    property var media: null

    readonly property var palette: media && media.palette ? media.palette : null

    // fallback when the server sends no palette: colors read from the cover image
    property color imageTint: "transparent"
    property color imageAccent: "transparent"

    // ---------------------------------------------------------------- fixed
    readonly property color background: "#15191d"
    readonly property color text: "#f1f3f4"
    readonly property color textSecondary: "#c9ced2"
    readonly property color textMuted: "#aeb4b9"
    readonly property color surface: Qt.rgba(1, 1, 1, 0.12)
    readonly property color surfaceSubtle: Qt.rgba(1, 1, 1, 0.07)
    readonly property color surfaceStrong: Qt.rgba(1, 1, 1, 0.14)
    readonly property color track: Qt.rgba(1, 1, 1, 0.18)
    readonly property color playButton: "#f1f3f4"
    readonly property color playButtonIcon: "#15191d"

    // ---------------------------------------------------------------- from the artwork
    readonly property color tint: palette && palette.background_dark ? _rgb(palette.background_dark, "#5a4630")
                                  : (imageTint.a > 0 ? _shade(imageTint) : "#5a4630")
    readonly property color accent: _readable(palette && palette.accent ? _rgb(palette.accent, "#f2c58a")
                                  : (imageAccent.a > 0 ? imageAccent : "#f2c58a"))
    readonly property color accentSoft: Qt.rgba(accent.r, accent.g, accent.b, 0.14)

    function _rgb(list, fallback) {
        if (!list || list.length < 3) return fallback;
        return Qt.rgba(list[0] / 255, list[1] / 255, list[2] / 255, 1);
    }

    // a deep, slightly saturated version of a color, usable as backdrop
    function _shade(c) {
        const h = c.hslHue < 0 ? 0 : c.hslHue;
        return Qt.hsla(h, Math.min(c.hslSaturation, 0.45), 0.26, 1);
    }

    function _luminance(c) {
        const ch = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    // lighten an accent until it reads well on the dark background (>= ~7:1)
    function _readable(c) {
        let out = c;
        for (let i = 0; i < 10 && _luminance(out) < 0.42; i++)
            out = Qt.rgba(out.r + (1 - out.r) * 0.2, out.g + (1 - out.g) * 0.2, out.b + (1 - out.b) * 0.2, 1);
        return out;
    }
}
