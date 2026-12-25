# Paicer visual identity

Open [the visual guide](index.html) in a browser from a checkout to see the mark at several sizes, typography, light and dark iPhone concepts, and the interactive homepage. The phone examples include planned features.

<img src="assets/Paicer-icon.svg" alt="Paicer app icon" width="120">

| Asset | Use |
|---|---|
| [Standalone P](assets/Paicer-mark.svg) | Favicon, and the logo on its own. Preserve the angle, opening and crop. |
| [Badge](assets/Paicer-badge.svg) | Beside the name, as in the website header, and on the iPhone app's welcome screen. Off-white P on burnt orange. |
| [Square icon](assets/Paicer-icon.svg) | Editable master on warm oat. Let the platform mask the corners. |
| [1024 px PNG](assets/Paicer-1024.png) | Opaque sRGB app icon export. |
| [Colors](assets/colors.css) | Shared palette and light and dark references. |

Use burnt orange for the mark, deeper orange for buttons with white text, and ocean blue for workout data and Coach. Keep the logo off everyday app screens.

The website's icons come from [Phosphor](https://phosphoricons.com), regular weight. The lifter for strength, which the iPhone app shares, is from [Material Design Icons](https://pictogrammers.com). The app's other icons are Apple's SF Symbols, which are only allowed in apps. The licenses are in `icon-licenses.txt` in `site/` and `ios/Paicer/`.

GitHub Pages publishes only `site/`. When the standalone mark changes, copy it to [site/paicer.svg](../../site/paicer.svg) in the same change. Give the badge the same shape, and copy it to [site/paicer-badge.svg](../../site/paicer-badge.svg) and `ios/Paicer/Assets.xcassets/Badge.imageset/`. The guide loads [the homepage](../../site/index.html) directly. When the square icon changes, re-export the PNG and copy it to `ios/Paicer/Assets.xcassets/AppIcon.appiconset/`.
