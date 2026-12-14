// Original Hilltop vector artwork. Coordinates use a 1024-point canvas.
// Render with the system AppKit bridge; no downloaded artwork or fonts.
ObjC.import('AppKit');
function run(args) {
    if (args.length !== 1) throw new Error('Expected a PNG output path');
    const size = 1024;
    const rep = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
        null, size, size, 8, 4, true, false, $.NSCalibratedRGBColorSpace, 0, 0);
    $.NSGraphicsContext.saveGraphicsState;
    $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(rep));
    function color(r, g, b, a) {
        return $.NSColor.colorWithCalibratedRedGreenBlueAlpha(r / 255, g / 255, b / 255, a === undefined ? 1 : a);
    }
    function point(x, y) { return $.NSMakePoint(x, y); }
    function gradient(path, top, bottom) {
        $.NSGradient.alloc.initWithStartingColorEndingColor(bottom, top).drawInBezierPathAngle(path, 90);
    }
    // An inset rounded tile leaves the native icon silhouette breathing room.
    const tile = $.NSBezierPath.bezierPathWithRoundedRectXRadiusYRadius($.NSMakeRect(80, 80, 864, 864), 194, 194);
    $.NSGraphicsContext.saveGraphicsState;
    tile.addClip;
    gradient(tile, color(255, 248, 225), color(233, 237, 202));
    // Warm sun above the valley between two broad green hills.
    const sun = $.NSBezierPath.bezierPathWithOvalInRect($.NSMakeRect(557, 598, 184, 184));
    gradient(sun, color(250, 196, 95), color(230, 155, 60));
    const back = $.NSBezierPath.bezierPath;
    back.moveToPoint(point(56, 310));
    back.curveToPointControlPoint1ControlPoint2(point(968, 324), point(491, 902), point(754, 755));
    back.lineToPoint(point(968, 56)); back.lineToPoint(point(56, 56)); back.closePath;
    gradient(back, color(132, 159, 91), color(77, 116, 70));
    const front = $.NSBezierPath.bezierPath;
    front.moveToPoint(point(56, 437));
    front.curveToPointControlPoint1ControlPoint2(point(968, 219), point(277, 718), point(589, 650));
    front.lineToPoint(point(968, 56)); front.lineToPoint(point(56, 56)); front.closePath;
    gradient(front, color(57, 111, 76), color(25, 70, 51));
    $.NSGraphicsContext.restoreGraphicsState;
    // A fine warm highlight keeps the cream edge readable on light desktops.
    color(255, 255, 255, 0.48).setStroke;
    tile.setLineWidth(3); tile.stroke;
    $.NSGraphicsContext.restoreGraphicsState;
    const png = rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $({}));
    if (!png.writeToFileAtomically($(args[0]), true)) throw new Error('Cannot write icon');
}
