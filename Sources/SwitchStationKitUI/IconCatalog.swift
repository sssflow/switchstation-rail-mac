import Foundation

/// Picker catalogs (ICON-02, U09 R8-2/R8-3). Everything is local: emoji are text, symbols are
/// SF Symbols that ship with macOS. Names are filtered at runtime so a symbol missing on an older
/// macOS never shows as a blank cell.
public enum IconCatalog {
    public struct Group: Identifiable, Sendable {
        public let name: String
        public let items: [String]
        public var id: String { name }
    }

    public static let emoji: [Group] = [
        Group(name: "Dev", items: split("🚀 🛠️ ⚙️ 🧪 💻 🖥️ ⌨️ 🖱️ 🧩 📦 🐞 🔧 🔨 🧰 📡 🛰️ 🤖 🧠 📊 📈 🗂️ 📁 📝 🔒 🔑 🧭 🗺️ 🏗️ 🚧 🔌 💾 🧬 🎛️ 🧮 📐 🛡️ 🌐 ☁️ ⚡ 🔥")),
        Group(name: "Objects", items: split("📱 📷 🎥 🎧 🎙️ 📺 ⏰ 🔦 💡 🕯️ 📚 📖 ✏️ 🖊️ 🖌️ 🖍️ 📌 📎 ✂️ 🗃️ 🧾 💳 💰 💎 🎁 🛒 🧸 🪄 🔭 🔬")),
        Group(name: "Nature", items: split("🌱 🌿 🍀 🌵 🌲 🌳 🌴 🍁 🌸 🌻 🌙 ☀️ ⭐️ 🌈 🌊 ❄️ 🔥 🌍 🐶 🐱 🦊 🐻 🐼 🐨 🦁 🐯 🐸 🐙 🦋 🐝 🐞 🦀 🐍 🦄 🐳 🦉")),
        Group(name: "Food", items: split("🍎 🍊 🍋 🍉 🍇 🍓 🍒 🥑 🌶️ 🥕 🍞 🧀 🍕 🍔 🌮 🍣 🍜 🍩 🍪 🎂 🍫 🍿 ☕️ 🍵 🧋 🍺 🍷")),
        Group(name: "Activity", items: split("⚽️ 🏀 🏈 ⚾️ 🎾 🏐 🏓 🏸 🥊 🎯 🎮 🕹️ 🎲 ♟️ 🎨 🎭 🎬 🎤 🎵 🎸 🎹 🥁 🏆 🥇 🚴 🏄 🧗 ⛷️")),
        Group(name: "Symbols", items: split("❤️ 🧡 💛 💚 💙 💜 🖤 🤍 ✅ ❌ ⚠️ ❓ ❗️ 💯 🔴 🟠 🟡 🟢 🔵 🟣 ⚫️ ⚪️ 🔶 🔷 🔺 ♻️ ⚛️ ☯️ ♾️ 🔆")),
        Group(name: "Flags", items: split("🏁 🚩 🏳️ 🏴 🇻🇳 🇺🇸 🇬🇧 🇯🇵 🇰🇷 🇨🇳 🇫🇷 🇩🇪 🇸🇬 🇦🇺 🇨🇦 🇪🇺")),
    ]

    public static let symbols: [Group] = [
        Group(name: "Dev", items: split("""
            terminal chevron.left.forwardslash.chevron.right curlybraces ladybug ant hammer wrench.and.screwdriver \
            gearshape cpu memorychip server.rack externaldrive cylinder.split.1x2 network point.3.connected.trianglepath.dotted \
            arrow.triangle.branch arrow.triangle.merge shippingbox cube puzzlepiece function sum command keyboard \
            doc.text folder lock key shield checkmark.seal bolt flame wand.and.stars sparkles cloud globe link
            """)),
        Group(name: "Devices", items: split("""
            desktopcomputer laptopcomputer display iphone ipad applewatch headphones gamecontroller printer tv \
            camera mic speaker.wave.2 wifi antenna.radiowaves.left.and.right battery.100 powerplug lightbulb \
            car airplane bicycle
            """)),
        Group(name: "Media", items: split("""
            photo film music.note play.rectangle video waveform paintbrush paintpalette pencil scribble \
            book newspaper text.book.closed bubble.left quote.bubble megaphone bell flag bookmark tag
            """)),
        Group(name: "Business", items: split("""
            chart.bar chart.line.uptrend.xyaxis chart.pie briefcase building.2 cart creditcard dollarsign.circle \
            banknote calendar clock envelope person person.2 house storefront list.bullet checklist tray archivebox
            """)),
        Group(name: "Science", items: split("""
            atom flask testtube.2 brain leaf globe.americas moon sun.max star tornado drop snowflake \
            pawprint fish bird tortoise hare stethoscope cross.case graduationcap
            """)),
        Group(name: "Shapes", items: split("""
            circle square triangle diamond hexagon seal heart star.circle circle.grid.2x2 square.grid.3x3 \
            infinity scope target viewfinder rectangle.3.group circle.hexagongrid
            """)),
    ]

    private static func split(_ s: String) -> [String] {
        s.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
