import QtQuick
import QtQuick.Shapes

Shape {
    id: drawing

    property string path
    property color color
    readonly property string sparkles: "M6 2c.6 3.700 1.800 4.900 5.500 5.500-3.700.6-4.900 1.800-5.500 5.500-.6-3.700-1.800-4.900-5.500-5.500 3.700-.6 4.900-1.800 5.500-5.500zM12.500 9.500c.3 1.900.9 2.500 2.800 2.800-1.900.3-2.500.9-2.800 2.800-.3-1.900-.9-2.500-2.800-2.800 1.900-.3 2.500-.9 2.800-2.800zM12.500 1c.2 1.300.7 1.800 2 2-1.300.2-1.800.7-2 2-.2-1.300-.7-1.800-2-2 1.300-.2 1.800-.7 2-2z"
    readonly property string bolt: "M9.500 1 3 9.200h4.200L6.500 15 13 6.800H8.800z"

    width: 16
    height: 16
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
        strokeWidth: -1
        fillColor: drawing.color

        PathSvg { path: drawing.path }
    }
}
