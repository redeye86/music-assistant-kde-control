import QtQuick
// records what would be shown; tests read `sent` and `lastTitle`
QtObject {
    enum Urgency { DefaultUrgency = -1, LowUrgency = 10, NormalUrgency = 50, HighUrgency = 70, CriticalUrgency = 90 }
    property string componentName
    property string eventId
    property string title
    property string text
    property string iconName
    property int urgency
    property bool autoDelete: true
    property list<QtObject> actions
    property int sent: 0
    property string lastTitle
    property string lastText
    function sendEvent() { sent++; lastTitle = title; lastText = text; }
    function close() {}
}
