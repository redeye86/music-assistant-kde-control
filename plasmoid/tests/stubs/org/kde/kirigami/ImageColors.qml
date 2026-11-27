import QtQuick
QtObject {
    property var source
    property var palette: []
    property color dominant: "#2f4a5c"
    property color average: "#2f4a5c"
    property color highlight: "#e0a458"
    function update() { palette = [dominant]; }
}
