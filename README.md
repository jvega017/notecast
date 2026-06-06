# Notecast

**Turn a folder of Markdown notes into a private podcast you can subscribe to. No API keys, no accounts, no cloud.**

Notecast reads your `.md` files, narrates each one with the text-to-speech engine already built into Windows, encodes them to MP3, and generates a complete podcast: an RSS feed and a clean landing page. Point any podcast app at the feed and your notes become a show you can listen to on a walk or a commute.

Everything is local and static. Host the output folder anywhere, or nowhere.

---

## Why

Reading and listening are different. A daily brief, a research summary, or a journal entry is easier to absorb with your eyes off the screen. Notecast gives your own writing a second life as audio, without sending a word to anyone else.

## Quick start

```powershell
# 1. Put some Markdown notes in examples/notes/ (or your own folder)
# 2. Edit notecast.config.json (title, your name, the folder, the public URL)
# 3. Build
./notecast.ps1
```

That produces `dist/` containing:
- `podcast.xml` — the RSS + iTunes feed
- `index.html` — a landing page with an audio player per episode
- `episodes/*.mp3` — one episode per note

Subscribe by pasting `<your-site>/podcast.xml` into any podcast app.

## Requirements

- **Windows PowerShell 5.1+** (uses the built-in `System.Speech` engine, so no setup)
- **ffmpeg** on your PATH for MP3 output. Without it, run `./notecast.ps1 -NoEncode` to emit WAV instead (valid in podcast feeds, just larger).

## Configuration

`notecast.config.json`:

| Key | What it does |
|---|---|
| `title`, `description`, `author` | Show metadata |
| `language` | e.g. `en-au`, `en-us` |
| `site_url` | The public base URL where you will host `dist/` (used in the feed) |
| `input_dir` | Folder of `.md` notes (relative to the config) |
| `output_dir` | Where to write the built site |
| `voice` | A specific installed voice name, or `""` for the system default |
| `rate` | Speech rate, -10 (slow) to 10 (fast), 0 is normal |
| `intro`, `outro` | Optional spoken bookends; `{title}` is substituted |
| `cover` | Optional path to a square cover image inside `output_dir` |

Episode dates come from a `YYYY-MM-DD` prefix on the filename, otherwise the file's modified date. Episode titles come from the first `# Heading`, otherwise the filename.

## Hosting

`dist/` is a static site. Any of these work:
- **Cloudflare Pages**: `npx wrangler pages deploy dist --project-name my-notecast`
- **GitHub Pages**: commit `dist/` to a `gh-pages` branch
- **Anything else**: S3, Netlify, a plain web server, even a local folder for testing

## How it works

1. Strip Markdown to plain prose (headings, code, links, tables removed).
2. Narrate to WAV with `System.Speech.Synthesis.SpeechSynthesizer`.
3. Encode WAV to MP3 with ffmpeg (96 kbps mono-friendly).
4. Emit an RSS 2.0 + iTunes feed and an HTML index.

No telemetry. No network calls. Your notes never leave the machine.

## License

MIT. See [LICENSE](LICENSE). Contributions welcome.
