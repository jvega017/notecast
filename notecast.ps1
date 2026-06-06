#requires -Version 5.1
<#
.SYNOPSIS
  Notecast: turn a folder of Markdown notes into a private podcast you can subscribe to.

.DESCRIPTION
  Scans an input folder for .md files, narrates each one to speech using the built-in
  Windows TTS engine (no API key, no account, no cloud), encodes to MP3 with ffmpeg,
  and generates a complete podcast: an RSS 2.0 + iTunes feed and a clean landing page.
  Point any podcast app at the feed URL and your notes become a show.

  Everything is local and static. Host the output folder anywhere (Cloudflare Pages,
  GitHub Pages, S3, a USB stick). No server required.

.PARAMETER Config
  Path to a notecast.config.json. Defaults to ./notecast.config.json next to this script.

.PARAMETER NoEncode
  Skip the ffmpeg MP3 step and keep WAV (use if ffmpeg is not installed).

.EXAMPLE
  ./notecast.ps1
  Builds the podcast from the folders named in notecast.config.json.

.NOTES
  MIT licensed. Requires Windows PowerShell 5.1+ (System.Speech) and, for MP3, ffmpeg on PATH.
#>
param(
  [string]$Config = (Join-Path $PSScriptRoot 'notecast.config.json'),
  [switch]$NoEncode
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $Config)) { throw "Config not found: $Config (copy notecast.config.json and edit it)" }
$cfg = Get-Content $Config -Raw -Encoding UTF8 | ConvertFrom-Json

$inputDir  = Resolve-Path (Join-Path (Split-Path $Config) $cfg.input_dir)
$outputDir = Join-Path (Split-Path $Config) $cfg.output_dir
$epDir     = Join-Path $outputDir 'episodes'
New-Item -ItemType Directory -Force -Path $epDir | Out-Null

$haveFfmpeg = [bool](Get-Command ffmpeg -ErrorAction SilentlyContinue)
$encode = (-not $NoEncode) -and $haveFfmpeg
if (-not $encode) { Write-Host 'NOTE: emitting WAV (ffmpeg not found or -NoEncode). Install ffmpeg for MP3.' -ForegroundColor Yellow }

# --- Markdown -> plain narration text -------------------------------------------------
function Convert-MarkdownToSpeech([string]$md) {
  $t = $md
  $t = $t -replace '(?s)```.*?```', ' '          # fenced code blocks
  $t = $t -replace '`([^`]+)`', '$1'             # inline code
  $t = $t -replace '!\[[^\]]*\]\([^)]*\)', ' '   # images
  $t = $t -replace '\[([^\]]+)\]\([^)]*\)', '$1' # links -> link text
  $t = $t -replace '(?m)^#{1,6}\s*', ''          # heading markers
  $t = $t -replace '(\*\*|__|\*|_)', ''          # bold/italic markers
  $t = $t -replace '(?m)^\s*[-*+]\s+', ''        # list bullets
  $t = $t -replace '(?m)^\s*>\s?', ''            # block quotes
  $t = $t -replace '\|', '. '                    # table pipes
  $t = $t -replace '&', ' and '
  $t = $t -replace '\s+', ' '
  return $t.Trim()
}
function Get-Title([string]$md, [string]$fallback) {
  $m = [regex]::Match($md, '(?m)^#\s+(.+)$')
  if ($m.Success) { return $m.Groups[1].Value.Trim() }
  return $fallback
}
function Xml([string]$s) { return ($s -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '"','&quot;') }

# --- TTS via built-in Windows engine --------------------------------------------------
Add-Type -AssemblyName System.Speech
function Invoke-Tts([string]$text, [string]$wavPath, [string]$voiceName, [int]$rate) {
  $synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
  if ($voiceName) { try { $synth.SelectVoice($voiceName) } catch { Write-Host "voice '$voiceName' not found, using default" -ForegroundColor Yellow } }
  $synth.Rate = $rate
  $synth.SetOutputToWaveFile($wavPath)
  $synth.Speak($text)
  $synth.Dispose()
}

# --- Build episodes -------------------------------------------------------------------
$episodes = @()
$notes = Get-ChildItem -Path $inputDir -Filter '*.md' -File | Sort-Object Name
if ($notes.Count -eq 0) { Write-Host "No .md notes found in $inputDir" -ForegroundColor Yellow }
foreach ($note in $notes) {
  $md = Get-Content $note.FullName -Raw -Encoding UTF8
  $title = Get-Title $md $note.BaseName
  $speech = Convert-MarkdownToSpeech $md
  if ($speech.Length -lt 10) { Write-Host "skip (empty): $($note.Name)"; continue }
  $intro = if ($cfg.intro) { ($cfg.intro -replace '\{title\}', $title) + ' ' } else { '' }
  $outro = if ($cfg.outro) { ' ' + $cfg.outro } else { '' }
  $full = "$intro$speech$outro"

  $slug = ($note.BaseName -replace '[^a-zA-Z0-9._-]', '-')
  $wav  = Join-Path $epDir "$slug.wav"
  $mp3  = Join-Path $epDir "$slug.mp3"
  $audioFile = if ($encode) { "$slug.mp3" } else { "$slug.wav" }
  $audioPath = if ($encode) { $mp3 } else { $wav }

  Write-Host "Narrating: $title  ($($full.Length) chars)"
  Invoke-Tts $full $wav $cfg.voice ([int]$cfg.rate)
  if ($encode) {
    & ffmpeg -y -loglevel error -i $wav -codec:a libmp3lame -b:a 96k $mp3
    Remove-Item $wav -ErrorAction SilentlyContinue
  }
  $len = (Get-Item $audioPath).Length
  # Episode date from filename (YYYY-MM-DD prefix) or file mtime.
  $dm = [regex]::Match($note.BaseName, '^(\d{4}-\d{2}-\d{2})')
  $date = if ($dm.Success) { $dm.Groups[1].Value } else { $note.LastWriteTime.ToString('yyyy-MM-dd') }
  $summary = ($speech.Substring(0, [Math]::Min(280, $speech.Length))).Trim()
  $episodes += [pscustomobject]@{ file=$audioFile; title=$title; date=$date; summary=$summary; length=$len; type=$(if($encode){'audio/mpeg'}else{'audio/wav'}) }
}

$episodes = @($episodes | Sort-Object { [datetime]$_.date } -Descending)

# --- RSS feed -------------------------------------------------------------------------
function Rfc822($d) { return ([datetime]::Parse($d)).ToUniversalTime().ToString('ddd, dd MMM yyyy HH:mm:ss') + ' GMT' }
$site = $cfg.site_url.TrimEnd('/')
$items = ''
foreach ($e in $episodes) {
  $items += @"

    <item>
      <title>$(Xml $e.title)</title>
      <description>$(Xml $e.summary)</description>
      <pubDate>$(Rfc822 $e.date)</pubDate>
      <enclosure url="$site/episodes/$($e.file)" length="$($e.length)" type="$($e.type)"/>
      <guid isPermaLink="false">$($e.file)-$($e.date)</guid>
      <itunes:explicit>false</itunes:explicit>
    </item>
"@
}
$nowR = (Get-Date).ToUniversalTime().ToString('ddd, dd MMM yyyy HH:mm:ss') + ' GMT'
$coverTag = if ($cfg.cover) { "<itunes:image href=`"$site/$($cfg.cover)`"/>" } else { '' }
$rss = @"
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel>
    <title>$(Xml $cfg.title)</title>
    <link>$site</link>
    <language>$($cfg.language)</language>
    <description>$(Xml $cfg.description)</description>
    <lastBuildDate>$nowR</lastBuildDate>
    <itunes:author>$(Xml $cfg.author)</itunes:author>
    <itunes:summary>$(Xml $cfg.description)</itunes:summary>
    <itunes:explicit>false</itunes:explicit>
    $coverTag$items
  </channel>
</rss>
"@
Set-Content -LiteralPath (Join-Path $outputDir 'podcast.xml') -Value $rss -Encoding UTF8

# --- Landing page ---------------------------------------------------------------------
$cards = ''
foreach ($e in $episodes) {
  $cards += @"
    <article class="ep">
      <div class="meta">$($e.date)</div>
      <h2>$(Xml $e.title)</h2>
      <p>$(Xml $e.summary)</p>
      <audio controls preload="none" src="episodes/$($e.file)"></audio>
    </article>
"@
}
$page = @"
<!doctype html><html lang="$($cfg.language)"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>$(Xml $cfg.title)</title>
<link rel="alternate" type="application/rss+xml" title="$(Xml $cfg.title)" href="podcast.xml">
<style>
:root{--bg:#0b0d12;--ink:#e8e6df;--muted:#a7a9b4;--accent:#7aa2f7}
*{margin:0;padding:0;box-sizing:border-box}
body{background:var(--bg);color:var(--ink);font-family:system-ui,-apple-system,Segoe UI,sans-serif;line-height:1.6;padding:48px 20px 100px}
.wrap{max-width:720px;margin:0 auto}
h1{font-size:34px;letter-spacing:-.02em;margin-bottom:6px}
.lede{color:var(--muted);margin-bottom:22px}
.sub{display:inline-block;border:1px solid var(--accent);color:var(--accent);text-decoration:none;font-size:13px;padding:9px 15px;border-radius:6px;margin-bottom:6px}
.feed{font-family:ui-monospace,monospace;font-size:12px;color:var(--muted);margin:8px 0 30px;word-break:break-all}
.ep{border-top:1px solid #21242c;padding:26px 0}
.meta{font-family:ui-monospace,monospace;font-size:11px;color:var(--muted);text-transform:uppercase;letter-spacing:.1em}
.ep h2{font-size:21px;margin:6px 0 8px}
.ep p{color:var(--muted);margin-bottom:14px}
audio{width:100%}
footer{margin-top:40px;font-size:12px;color:var(--muted)}
a{color:var(--accent)}
</style></head><body><div class="wrap">
  <h1>$(Xml $cfg.title)</h1>
  <div class="lede">$(Xml $cfg.description)</div>
  <a class="sub" href="podcast.xml">RSS feed</a>
  <div class="feed">Subscribe: paste $site/podcast.xml into any podcast app</div>
$cards
  <footer>Built with <a href="https://github.com/">Notecast</a> &middot; $($episodes.Count) episode(s) &middot; generated $(Get-Date -Format 'yyyy-MM-dd')</footer>
</div></body></html>
"@
Set-Content -LiteralPath (Join-Path $outputDir 'index.html') -Value $page -Encoding UTF8

Write-Host ""
Write-Host "Notecast built $($episodes.Count) episode(s) -> $outputDir" -ForegroundColor Green
Write-Host "  feed:  $outputDir\podcast.xml"
Write-Host "  page:  $outputDir\index.html"
Write-Host "  Host that folder anywhere, then subscribe to $site/podcast.xml"
