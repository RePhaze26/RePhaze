# rephaze.app website

Plain HTML, CSS and a little JavaScript. There's no build step: open `index.html` in a browser to preview it, and upload the folder as-is to host it.

## Before going live

Find and replace these placeholders in every `.html` file:

| Placeholder | Replace with |
|---|---|
| `OWNER` (in `https://github.com/OWNER/rephaze`) | Your GitHub user or organization name |
| `[MACOS REQUIREMENT]` | e.g. `macOS 26.4 or later · Apple silicon` |
| `data-u="hello"` | The part of the contact email before the @, if it isn't `hello` |

Also update the version in the header (`v0.3.6`) and the DMG name on the Install page with each release.

## Screenshots

Save five PNGs of the app in `assets/screens/`. Each one replaces its placeholder automatically:

- `file-types.png`
- `files.png`
- `profiles.png`
- `activity.png`
- `applications.png`

To capture a window: press ⇧⌘4, then Space, then click the RePhaze window. A 16:10 window works best. Dark mode matches the site.

## Files

- `index.html`, `features.html`, `install.html`, `help.html`, `privacy.html`, `about.html`, `404.html`: the pages. The header, sidebar and footer are repeated in each one, so change all of them together.
- `css/site.css`: all the styles.
- `js/site.js`: the mobile menu, the screenshot carousel, screenshot loading and the contact email link.
- `assets/`: background images, the icon and the favicon.

## Hosting

Works on GitHub Pages, Vercel, Netlify or any static host. `.nojekyll` tells GitHub Pages to serve the files exactly as they are.
