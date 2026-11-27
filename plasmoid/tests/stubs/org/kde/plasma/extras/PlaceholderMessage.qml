import QtQuick
import QtQuick.Controls as T
T.Label {
    property string iconName
    property string explanation
    property var helpfulAction
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
}
