// Writes "Skyline Neon.terminal", a Terminal.app profile in the Skyline palette.
// Run: swift make-profile.swift <out.terminal>
import AppKit

func hex(_ s: String, _ alpha: CGFloat = 1) -> NSColor {
    let v = Int(s.dropFirst(), radix: 16)!
    return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                   blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
}
func archived(_ o: Any) -> Data { try! NSKeyedArchiver.archivedData(withRootObject: o, requiringSecureCoding: false) }

let ansi: [(String, String)] = [
    ("Black", "#1B1236"), ("Red", "#FF4F6D"), ("Green", "#82FF78"), ("Yellow", "#FFD078"),
    ("Blue", "#7AA2FF"), ("Magenta", "#FF3CC8"), ("Cyan", "#3CF0FF"), ("White", "#D9D3F5"),
]
let bright: [(String, String)] = [
    ("Black", "#5A4E8C"), ("Red", "#FF7A92"), ("Green", "#B0FFA8"), ("Yellow", "#FFE3A8"),
    ("Blue", "#A8C2FF"), ("Magenta", "#FF85DE"), ("Cyan", "#9AF7FF"), ("White", "#FFFFFF"),
]

let font = NSFont(name: "SFMono-Regular", size: 13) ?? NSFont(name: "Menlo-Regular", size: 13)!
var profile: [String: Any] = [
    "name": "Skyline Neon",
    "type": "Window Settings",
    "ProfileCurrentVersion": 2.07,
    // Slightly see-through with blur, so the live wallpaper glows behind the text.
    "BackgroundColor": archived(hex("#120A26", 0.9)),
    "BackgroundBlur": 0.6,
    "TextColor": archived(hex("#E8E3FF")),
    "TextBoldColor": archived(hex("#FFFFFF")),
    "CursorColor": archived(hex("#FF3CC8")),
    "SelectionColor": archived(hex("#3B2470")),
    "CursorType": 2,          // vertical bar
    "CursorBlink": true,
    "Font": archived(font),
    "FontAntialias": true,
    "UseBrightBold": true,
]
for (name, c) in ansi { profile["ANSI\(name)Color"] = archived(hex(c)) }
for (name, c) in bright { profile["ANSIBright\(name)Color"] = archived(hex(c)) }

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Skyline Neon.terminal"
let data = try! PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
try! data.write(to: URL(fileURLWithPath: out))
print("wrote \(out) (font \(font.fontName))")
