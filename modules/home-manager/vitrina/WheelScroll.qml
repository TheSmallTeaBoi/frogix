import QtQuick
import "."

/* Wheel and touchpad scrolling for a Flickable or a list view, declared inside
   it. Flickable's own handling turns the many small turns of a high resolution
   wheel into next to no movement, so the distance is worked out here: small
   turns and touchpads move at once, whole notches glide. */
WheelHandler {
    id: root

    required property Flickable view
    readonly property real top: view.originY - view.topMargin
    readonly property real bottom: Math.max(top, view.originY + view.contentHeight + view.bottomMargin - view.height)

    property NumberAnimation glide: NumberAnimation {
        target: root.view
        property: "contentY"
        duration: Motion.fade
        easing.type: Easing.OutCubic
    }

    function within(y) {
        return Math.max(top, Math.min(bottom, y))
    }

    // on the view itself: its content can be narrower than what is on screen
    parent: view
    // with nothing to scroll, the wheel belongs to whatever is around it
    enabled: bottom > top
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad

    onWheel: event => {
        const from = glide.running ? glide.to : view.contentY
        if (event.pixelDelta.y !== 0) {
            glide.stop()
            view.contentY = within(view.contentY - event.pixelDelta.y * 1.5)
        } else if (Math.abs(event.angleDelta.y) < 120) {
            glide.stop()
            view.contentY = within(from - event.angleDelta.y / 120 * 110)
        } else {
            glide.stop()
            glide.to = within(from - event.angleDelta.y / 120 * 110)
            glide.start()
        }
    }
}
