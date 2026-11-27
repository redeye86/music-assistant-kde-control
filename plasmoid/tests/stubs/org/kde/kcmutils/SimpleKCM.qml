import QtQuick
import QtQuick.Controls as T
T.ScrollView { default property alias content: inner.data; Item { id: inner; implicitWidth: childrenRect.width; implicitHeight: childrenRect.height } }
