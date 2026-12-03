# Card Stand: local Claude helper (for testing on this computer only)
#
# Lets the card stand app read card photos with the Claude Code you are already signed into,
# using your Claude plan instead of a paid API key. It only listens on this computer
# (http://localhost:8787) and only answers the card stand web app. Close this window to stop it.
#
# Nothing secret is stored here: Claude Code keeps its own sign-in.

$Port   = 8787
$Model  = ''   # leave empty to use your usual Claude Code model, or set e.g. 'sonnet' for faster reads
$AllowedOrigins = @('https://gleslie271.github.io', 'http://localhost', 'http://127.0.0.1')
$MaxBytes = 10MB
$TimeoutSec = 120

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$Host.UI.RawUI.WindowTitle = 'Card Stand - Claude helper'

function Say($text, $color = 'Gray') { Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $text) -ForegroundColor $color }
function Quit($text) { Write-Host ''; Write-Host $text -ForegroundColor Red; Write-Host ''; exit 1 }

# ---- find Claude Code ----
$claude = $null
$cmd = Get-Command claude -ErrorAction SilentlyContinue | Select-Object -First 1
if ($cmd) { $claude = $cmd.Source }
if (-not $claude) {
  foreach ($p in @("$env:USERPROFILE\.local\bin\claude.exe", "$env:APPDATA\npm\claude.cmd", "$env:LOCALAPPDATA\Programs\claude\claude.exe")) {
    if (Test-Path $p) { $claude = $p; break }
  }
}
if (-not $claude) {
  Quit ("Claude Code isn't installed on this computer (or isn't on the PATH).`n" +
        "Install it from https://claude.com/claude-code, open a new terminal, run 'claude' once and sign in, then start this helper again.")
}

$work = Join-Path $env:TEMP 'card-stand-helper'
New-Item -ItemType Directory -Force -Path $work | Out-Null

# Use the newer safety flags only if this Claude Code version has them.
$help = ''
try { $help = (& $claude --help 2>&1 | Out-String) } catch {}
$version = ''
try { $version = (& $claude --version 2>&1 | Out-String).Trim() } catch {}
$flags = @('-p', '--output-format', 'json', '--allowedTools', 'Read')
if ($help -match '--tools ')                    { $flags += @('--tools', 'Read') }
if ($help -match '--no-session-persistence')    { $flags += '--no-session-persistence' }
if ($Model)                                     { $flags += @('--model', $Model) }

$Prompt = 'Use the Read tool to open the image file FILE . It is a photo of a Pokemon trading card taken at a card stand. Read what is printed on it. ' +
  'Reply with ONLY one JSON object, no other text, with exactly these keys: ' +
  'is_pokemon_card (true or false); ' +
  'language (ja = Japanese, zh-tw = Traditional Chinese, zh-cn = Simplified Chinese, en = English, unknown if you cannot tell); ' +
  'set_code (the set code printed at the bottom left next to the regulation mark, e.g. SV2a, SV4a, sv8, SC2a, CSM1aC, s12a, letters and case exactly as printed; for English cards that only show a set symbol give the usual abbreviation if you know it, else an empty string); ' +
  'number (the collector number before the slash, e.g. 201 from 201/165); ' +
  'name (the Pokemon or card name as printed); ' +
  'set_name (the set name in English if you recognise it, else an empty string); ' +
  'notes (anything that makes the reading uncertain such as glare, blur or the card being cut off, else an empty string). ' +
  'If it is not a Pokemon card, set is_pokemon_card to false and leave the other text fields empty.'

function Send($ctx, $status, $obj) {
  $res = $ctx.Response
  $json = if ($obj -is [string]) { $obj } else { $obj | ConvertTo-Json -Compress -Depth 5 }
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $res.StatusCode = $status
  $res.ContentType = 'application/json; charset=utf-8'
  $res.ContentLength64 = $bytes.Length
  $res.OutputStream.Write($bytes, 0, $bytes.Length)
  $res.OutputStream.Close()
}

function Read-Card($ctx) {
  $req = $ctx.Request
  if ($req.ContentLength64 -le 0 -or $req.ContentLength64 -gt $MaxBytes) { return Send $ctx 413 @{ error = 'The photo is missing or too big.' } }
  $id = [Guid]::NewGuid().ToString('N')
  $img = Join-Path $work "card-$id.jpg"
  $inF = Join-Path $work "in-$id.txt"; $outF = Join-Path $work "out-$id.txt"; $errF = Join-Path $work "err-$id.txt"
  try {
    $fs = [IO.File]::Create($img); $req.InputStream.CopyTo($fs); $fs.Close()
    [IO.File]::WriteAllText($inF, $Prompt.Replace('FILE', $img), (New-Object Text.UTF8Encoding $false))
    $t0 = Get-Date
    $p = Start-Process -FilePath $claude -ArgumentList $flags -WorkingDirectory $work -NoNewWindow -PassThru `
         -RedirectStandardInput $inF -RedirectStandardOutput $outF -RedirectStandardError $errF
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
      try { $p.Kill() } catch {}
      return Send $ctx 504 @{ error = 'Claude took too long to read the photo. Try again.' }
    }
    $out = ''; if (Test-Path $outF) { $out = [IO.File]::ReadAllText($outF, [Text.Encoding]::UTF8) }
    $reply = $null; try { $reply = $out | ConvertFrom-Json } catch {}
    if (-not $reply) {
      $err = ''; if (Test-Path $errF) { $err = [IO.File]::ReadAllText($errF) }
      $msg = ($err + ' ' + $out).Trim(); if ($msg.Length -gt 300) { $msg = $msg.Substring(0, 300) }
      return Send $ctx 502 @{ error = "Claude Code didn't answer. $msg" }
    }
    if ($reply.is_error) {
      $msg = "$($reply.result)"
      if ($msg -match 'login|log in|auth|API key') { $msg = "Claude Code isn't signed in. Open a terminal, run 'claude', sign in, then try again. ($msg)" }
      elseif ($msg -match 'limit|usage') { $msg = "Your Claude plan's usage limit was reached. ($msg)" }
      return Send $ctx 502 @{ error = $msg }
    }
    $text = "$($reply.result)"
    $a = $text.IndexOf('{'); $b = $text.LastIndexOf('}')
    if ($a -lt 0 -or $b -le $a) { return Send $ctx 502 @{ error = "Couldn't understand Claude's answer. Try another photo." } }
    $card = $text.Substring($a, $b - $a + 1)
    try { $null = $card | ConvertFrom-Json } catch { return Send $ctx 502 @{ error = "Couldn't understand Claude's answer. Try another photo." } }
    Say ("Read a card in {0:N1}s" -f ((Get-Date) - $t0).TotalSeconds) 'Green'
    Send $ctx 200 $card
  } finally {
    foreach ($f in @($img, $inF, $outF, $errF)) { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue }
  }
}

function Handle($ctx) {
  $req = $ctx.Request; $res = $ctx.Response
  $origin = $req.Headers['Origin']
  if ($origin) {
    $ok = $false
    foreach ($o in $AllowedOrigins) { if ($origin -eq $o -or $origin.StartsWith("$o`:")) { $ok = $true } }
    if (-not $ok) { Say "Turned away a request from $origin" 'Yellow'; return Send $ctx 403 @{ error = 'This helper only answers the card stand app.' } }
    $res.AddHeader('Access-Control-Allow-Origin', $origin)
    $res.AddHeader('Vary', 'Origin')
    $res.AddHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
    $res.AddHeader('Access-Control-Allow-Headers', 'content-type')
    $res.AddHeader('Access-Control-Allow-Private-Network', 'true')
    $res.AddHeader('Access-Control-Max-Age', '600')
  }
  $path = $req.Url.AbsolutePath.TrimEnd('/')
  if ($req.HttpMethod -eq 'OPTIONS') { $res.StatusCode = 204; $res.Close(); return }
  if ($req.HttpMethod -eq 'GET' -and ($path -eq '/health' -or $path -eq '')) { return Send $ctx 200 @{ ok = $true; app = 'card-stand-helper'; version = 1; claude = $version } }
  if ($req.HttpMethod -eq 'POST' -and $path -eq '/scan') {
    if (-not $origin) { return Send $ctx 403 @{ error = 'This helper only answers the card stand app.' } }
    Say 'Reading a card photo...' 'Cyan'
    return Read-Card $ctx
  }
  Send $ctx 404 @{ error = 'Not found' }
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
try { $listener.Start() } catch {
  Quit ("Couldn't start on port $Port. Is the helper already open in another window?`n$($_.Exception.Message)")
}

Write-Host ''
Write-Host '  Card Stand - Claude helper is running' -ForegroundColor Green
Write-Host "  Claude Code: $version"
Write-Host "  Listening on http://localhost:$Port (this computer only)"
Write-Host '  In the app: Settings > Test with Claude on this computer > turn it on.'
Write-Host '  Keep this window open while testing. Close it to stop.'
Write-Host ''

try {
  while ($listener.IsListening) {
    $task = $listener.GetContextAsync()
    while (-not $task.AsyncWaitHandle.WaitOne(500)) {}
    $ctx = $task.GetAwaiter().GetResult()
    try { Handle $ctx } catch {
      Say "Error: $($_.Exception.Message)" 'Red'
      try { Send $ctx 500 @{ error = "Helper error: $($_.Exception.Message)" } } catch {}
    }
  }
} finally { $listener.Stop() }
