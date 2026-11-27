import QtQuick
QtObject {
    property string text
    property bool enabled: true
    property ActionIcon icon: ActionIcon {}
    signal triggered()
}
