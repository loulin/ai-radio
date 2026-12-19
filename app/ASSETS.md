# Asset sources and licenses

## Atmosphere artwork

`assets/images/atmosphere_on_air.jpg`, `atmosphere_paper.jpg`, `atmosphere_live.jpg` and `atmosphere_library.jpg` were generated for Midnight FM on 2026-12-16 with the project's local Qwen-Image tooling. The prompts were written for this project; the images contain no third-party photographs, logos, identifiable people or location-specific artwork. They are included as original project assets and may be redistributed with this repository.

## Fonts

| Asset | Upstream | License |
| :--- | :--- | :--- |
| `NotoSerifSC-Regular.otf`, `NotoSerifSC-Medium.otf` | [Google Fonts: Noto Serif SC](https://fonts.google.com/noto/specimen/Noto+Serif+SC) | SIL Open Font License 1.1 |
| `NotoSansSC-Regular.otf`, `NotoSansSC-Medium.otf` | [Google Fonts: Noto Sans SC](https://fonts.google.com/noto/specimen/Noto+Sans+SC) | SIL Open Font License 1.1 |
| `Inter-VariableFont_opsz_wght.ttf` | [Inter](https://github.com/rsms/inter) | SIL Open Font License 1.1 |

The license texts shipped with the font packages are in `assets/fonts/OFL-*.txt`. Copyright notices remain with the upstream authors.

## Launcher icons

The Midnight FM copper crescent-and-signal app mark (`#C46A3C` background, `#F5EDE0` foreground) is stored as vector and 1024px masters in `assets/icon/` and exported to:

- iOS: `ios/Runner/Assets.xcassets/AppIcon.appiconset/` (15 opaque PNG sizes from 20px to 1024px)
- Android: `android/app/src/main/res/mipmap-*/ic_launcher.png` (legacy) and `mipmap-anydpi-v26/ic_launcher.xml` + `mipmap-*/ic_launcher_foreground.png` + `values/ic_launcher_background.xml` (adaptive icon); `res/drawable/ic_stat_midnight_fm.xml` is the white transparent-background silhouette used as the media notification's small icon (derived from the same foreground mark)
- Web: `../web/public/` (`favicon.svg`, `favicon.ico`, `favicon-16x16.png`, `favicon-32x32.png`, `apple-touch-icon.png`, `icon-192.png`, `icon-512.png`, `icon-512-maskable.png`, `site.webmanifest`)
