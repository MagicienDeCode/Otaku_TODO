import Foundation

// Build helper: makes the 1024 px app icon master from the default character.
// Usage: icontool <source image> <output.png>

let args = CommandLine.arguments
guard args.count == 3 else {
    fputs("usage: icontool <source> <output.png>\n", stderr)
    exit(2)
}
var options = CharacterShaper.Options()
options.outputPixelSize = 1024
options.marginFraction = 0.06
do {
    let image = try CharacterShaper.shape(fileURL: URL(fileURLWithPath: args[1]), options: options)
    guard let png = CharacterShaper.pngData(image) else { throw CharacterShaperError.unreadable }
    try png.write(to: URL(fileURLWithPath: args[2]))
} catch {
    fputs("icontool: \(error)\n", stderr)
    exit(1)
}
