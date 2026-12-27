// swift ios/Tools/LandMask.swift /path/to/ne_50m_land.geojson ios/FlightLog/LandMask.png
// Natural Earth 1:50m physical land, public domain. This is a single-channel geographic
// lookup table, equirectangular (west-to-east, north-to-south), with no political boundaries.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let source = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let obj = try JSONSerialization.jsonObject(with: source) as! [String: Any]
let features = obj["features"] as! [[String: Any]]
let width = 8192, height = 4096
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
context.setFillColor(gray: 0, alpha: 1)
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
context.setFillColor(gray: 1, alpha: 1)

func polygon(_ coordinates: [[[Double]]]) {
    context.beginPath()
    for ring in coordinates {
        let path = ring.map { CGPoint(x: ($0[0] + 180) * Double(width) / 360, y: ($0[1] + 90) * Double(height) / 180) }
        context.addLines(between: path)
        context.closePath()
    }
    context.fillPath(using: .evenOdd)
}

for f in features {
    let g = f["geometry"] as! [String: Any]
    if g["type"] as? String == "Polygon" { polygon(g["coordinates"] as! [[[Double]]]) }
    else { for part in g["coordinates"] as! [[[[Double]]]] { polygon(part) } }
}

let output = URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL
let png = CGImageDestinationCreateWithURL(output, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(png, context.makeImage()!, nil)
precondition(CGImageDestinationFinalize(png))
