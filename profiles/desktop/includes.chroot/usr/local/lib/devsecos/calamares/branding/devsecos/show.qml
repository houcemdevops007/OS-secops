/* Diaporama affiché pendant la copie des fichiers (slideshowAPI 2) */
import QtQuick 2.15
import calamares.slideshow 1.0

Presentation {
    id: presentation

    Timer {
        id: advanceTimer
        interval: 7000
        running: presentation.activatedInCalamares
        repeat: true
        onTriggered: presentation.goToNextSlide()
    }

    Slide { Image { anchors.fill: parent; source: "slide1.png"; fillMode: Image.PreserveAspectFit; smooth: true } }
    Slide { Image { anchors.fill: parent; source: "slide2.png"; fillMode: Image.PreserveAspectFit; smooth: true } }
    Slide { Image { anchors.fill: parent; source: "slide3.png"; fillMode: Image.PreserveAspectFit; smooth: true } }
    Slide { Image { anchors.fill: parent; source: "slide4.png"; fillMode: Image.PreserveAspectFit; smooth: true } }
    Slide { Image { anchors.fill: parent; source: "slide5.png"; fillMode: Image.PreserveAspectFit; smooth: true } }

    function onActivate() { presentation.currentSlide = 0; }
    function onLeave() { }
}
