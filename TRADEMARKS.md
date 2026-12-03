# Trademarks

The source code in this repository is licensed under the Apache License 2.0 ([LICENSE](LICENSE)). That license
covers the code. It does **not** give any right to use the SwitchStation names, logo or icons (section 6 of the
license says the same).

## What is not covered by Apache-2.0

- The names "SwitchStation", "SwitchStation Rail", "SwitchStation Workspace" and "SwitchStation Remote".
- The SwitchStation logo and these files, which are kept in the repository so that an official build can be made
  from it:
  - `Resources/AppIcon.icns`
  - `Resources/MenuBarIcon.png`
  - `Resources/MenuBarIcon@2x.png`
  - `Resources/FamilyRemote.png`
  - `docs/images/logo.png`
  - `docs/images/icon-workspace.png`
  - `docs/images/icon-remote.png`

## Building it yourself

You may build and run the code as it is for your own use, including with these names and icons. A company or
team may also build it and run it for its own people on its own Macs, with these names and icons, as long as
that build is not given to anyone outside it.

## Distributing your own build

If you distribute a build you made (a fork, a package, a binary), please:

- give it your own name, one that does not include "SwitchStation";
- replace the icons listed above with your own;
- change the bundle identifier (`CFBundleIdentifier` in `Resources/Info.plist`, currently
  `com.sssflow.switchstation.rail`) so it is not mistaken for, and does not replace, the official app;
- do not present it as an official SwitchStation build or as made or endorsed by SSS Flow.

The app name, website and links are kept in one file so this is easy:
`Sources/SwitchStationRail/Branding/RailBranding.swift`. Change it together with `CFBundleName` and
`CFBundleDisplayName` in `Resources/Info.plist`, and the icons. Settings > About only says "Official build" for a
build signed by SSS Flow; every other build says "Community build".

Saying that your project is "based on SwitchStation Rail", with a link to this repository, is fine and welcome.

Questions: switchstation@sssflow.com
