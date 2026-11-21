import QtQuick 2.0
import QtMultimedia
import calamares.slideshow 1.0

Presentation
{
    id: presentation

    function startCurrentVideo() {
        if (currentSlide === 0)
            slide1Player.play()
        else
            slide2Player.play()
    }

    function stopVideos() {
        slide1Player.stop()
        slide2Player.stop()
    }

    Timer {
        id: slideTimer
        interval: presentation.currentSlide === 0 ? 29840 : 20620
        running: false
        repeat: true
        onTriggered: presentation.goToNextSlide()
    }

    MediaPlayer {
        id: slide1Player
        source: "./slideshow/slide1-new.mp4"
        videoOutput: slide1Video
        audioOutput: AudioOutput { muted: true }
    }

    MediaPlayer {
        id: slide2Player
        source: "./slideshow/slide2-new.mp4"
        videoOutput: slide2Video
        audioOutput: AudioOutput { muted: true }
    }

    onCurrentSlideChanged: {
        stopVideos()
        startCurrentVideo()
    }

    function onActivate() {
        startCurrentVideo()
        slideTimer.start()
    }

    function onLeave() {
        slideTimer.stop()
        stopVideos()
    }

    Slide {
        anchors.fill: parent

        VideoOutput {
            id: slide1Video
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectCrop
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: slide1Column.implicitHeight + 36
            color: "#000000"
            opacity: 0.65
        }

        Column {
            id: slide1Column
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 24
            anchors.bottomMargin: 18
            spacing: 8

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "white"
                font.pixelSize: 22
                font.bold: true
                text: "Welcome to Synapse Linux!"
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#d7f3ff"
                font.pixelSize: 15
                text: "Auto White/Dark theme. KZones with 7 premade Snap Layouts for maximum productivity. Run window in Windows 11 style. Inspired UX with Matte Glass material."
            }
        }
    }

    Slide {
        anchors.fill: parent

        VideoOutput {
            id: slide2Video
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectCrop
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: slide2Column.implicitHeight + 36
            color: "#0b2e18"
            opacity: 0.72
        }

        Column {
            id: slide2Column
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 24
            anchors.bottomMargin: 18
            spacing: 8

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "white"
                font.pixelSize: 22
                font.bold: true
                text: "Инсталирай и започни"
            }

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                color: "#d7f3ff"
                font.pixelSize: 15
                text: "Cachy OS core, BTRFS auto snapshots - so you won't worry about broken OS after updates. RE partition with XFCE - if something breaks and Snapper doesn't work - you won't stay on black screen. Hotpatch support for 99.99% uptime with fewer restarts."
            }
        }
    }
}
