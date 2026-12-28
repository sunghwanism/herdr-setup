# Installs herdr plus its agent skill, integrations, plugins, shortcuts and graphify on Windows.
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/sunghwanism/herdr-setup/main/install.ps1 | iex"
#
# HERDR_SETUP_BASE_URL    where to fetch config/ from when not run from a clone
#
# Keep this file ASCII: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
# Never call `exit` here: under `irm | iex` it would close the user's shell.

& {
    $ErrorActionPreference = "Stop"
    $baseUrl = if ($env:HERDR_SETUP_BASE_URL) { $env:HERDR_SETUP_BASE_URL } else { "https://raw.githubusercontent.com/sunghwanism/herdr-setup/main" }
    $config = if ($env:HERDR_CONFIG_PATH) { $env:HERDR_CONFIG_PATH } else { Join-Path $env:APPDATA "herdr\config.toml" }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $failed = @()

    function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }
    function Write-Log([string]$Text) { Write-Host "  $Text" }
    function Write-Problem([string]$Text) { Write-Host "  ! $Text" -ForegroundColor Yellow }
    function Test-Command([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

    function Get-SetupFile([string]$Name) {
        if ($PSScriptRoot) {
            $local = Join-Path (Join-Path $PSScriptRoot "config") $Name
            if (Test-Path -LiteralPath $local) { return [IO.File]::ReadAllText($local) }
        }
        return [string](Invoke-RestMethod -UseBasicParsing "$baseUrl/config/$Name")
    }

    # Runs herdr and returns its stdout. Check $LASTEXITCODE afterwards.
    function Invoke-Herdr {
        $ErrorActionPreference = "Continue"   # 5.1 turns native stderr into errors
        $previous = [Console]::OutputEncoding
        try {
            [Console]::OutputEncoding = $utf8
            return ((& herdr @args) -join "`n")
        } finally {
            [Console]::OutputEncoding = $previous
        }
    }

    if (-not (Test-Command git)) { throw "'git' is required: winget install Git.Git, then open a new terminal" }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $plugins = Get-SetupFile "plugins.txt"
    $keys = Get-SetupFile "keys.windows.toml"
    $rule = Get-SetupFile "claude-multi-agent.md"

    Write-Step "herdr"
    if (Test-Command herdr) {
        Write-Log "already installed: $(Invoke-Herdr --version) (update with: herdr update)"
    } else {
        # A child process, because the official installer may call exit.
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "irm https://herdr.dev/install.ps1 | iex" | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "herdr installation failed" }
        $env:Path = [Environment]::GetEnvironmentVariable("Path", "User") + ";" + $env:Path
        if (-not (Test-Command herdr)) { throw "herdr was installed but is not on PATH; open a new terminal and run this again" }
    }

    Write-Step "Agent skill"
    $skill = Invoke-Herdr --skill
    if ($LASTEXITCODE -ne 0 -or -not $skill) {
        Write-Problem "this herdr cannot print its skill; run: herdr update"
        $failed += "skill"
    } else {
        # Copies instead of links: symlinks need admin or developer mode on Windows.
        foreach ($root in ".agents", ".claude") {
            $dir = Join-Path $HOME "$root/skills/herdr"
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            [IO.File]::WriteAllText((Join-Path $dir "SKILL.md"), "$skill`n", $utf8)
            Write-Log $dir
        }
    }

    # Appends the multi-agent rule to Claude Code's user memory, once.
    Write-Step "Claude Code multi-agent rule"
    if (-not (Test-Command claude)) {
        Write-Log "'claude' not found, skipped"
    } else {
        $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME ".claude" }
        $memory = Join-Path $claudeDir "CLAUDE.md"
        $heading = ($rule -split "\r?\n")[0]
        $old = if (Test-Path -LiteralPath $memory) { [IO.File]::ReadAllText($memory, $utf8) } else { "" }
        if ($old.Contains($heading)) {
            Write-Log "already in $memory, left as is"
        } else {
            New-Item -ItemType Directory -Force -Path $claudeDir | Out-Null
            if ($old) {
                $backup = "$memory.bak.$(Get-Date -Format yyyyMMddHHmmss)"
                Copy-Item -LiteralPath $memory -Destination $backup
                Write-Log "backup: $backup"
                $old = $old.TrimEnd() + "`n`n"
            }
            [IO.File]::WriteAllText($memory, $old + $rule, $utf8)
            Write-Log "added to $memory"
        }
    }

    # herdr needs the agent's config directory, which exists after its first run.
    Write-Step "Agent integrations"
    foreach ($pair in @("claude", "claude"), @("codex", "codex"), @("antigravity-cli", "agy")) {
        $target, $command = $pair
        if (-not (Test-Command $command)) { Write-Log "${target}: '$command' not found, skipped"; continue }
        Invoke-Herdr integration install $target | Out-Host
        if ($LASTEXITCODE -eq 0) { Write-Log "${target}: installed" }
        else { Write-Problem "${target}: run '$command' once, sign in, then: herdr integration install $target" }
    }

    Write-Step "Plugins"
    $listed = Invoke-Herdr plugin list --json
    if ($LASTEXITCODE -ne 0) { throw "cannot list herdr plugins" }
    $installed = @(($listed | ConvertFrom-Json).result.plugins | ForEach-Object { $_.plugin_id })
    foreach ($line in $plugins -split "\r?\n") {
        if (-not $line.Trim() -or $line.StartsWith("#")) { continue }
        $id, $source, $ref, $platforms = $line.Trim() -split "\|"
        if (($platforms -split ",") -notcontains "windows") { Write-Log "${id}: not available on Windows, skipped"; continue }
        if ($installed -contains $id) { Write-Log "${id}: already installed"; continue }
        Write-Log "${id}: installing"
        $installArgs = @("plugin", "install", $source, "--yes")
        if ($ref -ne "-") { $installArgs += @("--ref", $ref) }
        Invoke-Herdr @installArgs | Out-Host
        if ($LASTEXITCODE -ne 0) { Write-Problem "${id}: installation failed"; $failed += $id }
    }

    # Appends only the shortcuts whose key is not used yet; existing lines stay as they are.
    Write-Step "Shortcuts"
    $exists = Test-Path -LiteralPath $config
    $current = if ($exists) { [IO.File]::ReadAllText($config) } else { "onboarding = false`n`n[experimental]`npane_history = false`n" }
    $used = (($current -split "\r?\n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n").Replace("'", '"')
    $added = @()
    foreach ($block in ($keys -split '(?m)^(?=\[\[keys\.command\]\])' | Where-Object { $_ -match '^\[\[keys' })) {
        $key = [regex]::Match($block, '(?m)^key = "([^"]+)"').Groups[1].Value
        if ($used.Contains("`"$key`"")) { Write-Log "${key}: already in your config, left as is" }
        else { $added += $block.Trim() }
    }
    if (-not $added) {
        Write-Log "nothing to add"
    } else {
        $merged = $current.TrimEnd() + "`n`n" + ($added -join "`n`n") + "`n"
        $candidate = Join-Path ([IO.Path]::GetTempPath()) "herdr-setup-$([guid]::NewGuid().ToString('N')).toml"
        $previousPath = $env:HERDR_CONFIG_PATH
        try {
            [IO.File]::WriteAllText($candidate, $merged, $utf8)
            $env:HERDR_CONFIG_PATH = $candidate
            Invoke-Herdr config check | Out-Host
            $valid = $LASTEXITCODE -eq 0
        } finally {
            $env:HERDR_CONFIG_PATH = $previousPath
            Remove-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
        }
        if (-not $valid) {
            Write-Problem "the merged config is not valid, $config was not changed"
            $failed += "shortcuts"
        } else {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $config) | Out-Null
            if ($exists) {
                $backup = "$config.bak.$(Get-Date -Format yyyyMMddHHmmss)"
                Copy-Item -LiteralPath $config -Destination $backup
                Write-Log "backup: $backup"
            }
            [IO.File]::WriteAllText($config, $merged, $utf8)
            Write-Log "added $($added.Count) shortcuts to $config"
            $ErrorActionPreference = "Continue"
            & herdr server reload-config *> $null   # no server running is fine
            $ErrorActionPreference = "Stop"
        }
    }

    # Installs the graphify CLI, then its skill for each agent found (user-wide, not in this directory).
    Write-Step "graphify"
    $ErrorActionPreference = "Continue"   # uv and graphify write progress to stderr
    if (Test-Command graphify) {
        Write-Log "already installed: $(& graphify --version) (update with: uv tool upgrade graphifyy)"
    } else {
        if (-not (Test-Command uv)) {
            Write-Log "installing uv (needed to install graphify)"
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "irm https://astral.sh/uv/install.ps1 | iex" | Out-Host
            $env:Path = "$HOME\.local\bin;" + $env:Path
        }
        if (Test-Command uv) {
            # The PyPI package is graphifyy (double y); the command is graphify.
            & uv tool install graphifyy | Out-Host
            $bin = & uv tool dir --bin
            if (($env:Path -split ";") -notcontains $bin) {
                & uv tool update-shell | Out-Host
                $env:Path = "$bin;" + $env:Path
            }
        }
    }
    if (-not (Test-Command graphify)) {
        Write-Problem "graphify: installation failed"
        $failed += "graphify"
    } else {
        foreach ($pair in @("claude", "claude"), @("codex", "codex"), @("antigravity", "agy")) {
            $target, $command = $pair
            if (-not (Test-Command $command)) { Write-Log "${target}: '$command' not found, skipped"; continue }
            # For Claude Code, graphify also adds a section to CLAUDE.md.
            if ($target -eq "claude") {
                $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME ".claude" }
                $memory = Join-Path $claudeDir "CLAUDE.md"
                if ((Test-Path -LiteralPath $memory) -and ([IO.File]::ReadAllText($memory, $utf8) -notmatch '(?m)^# graphify\r?$')) {
                    $backup = "$memory.bak.$(Get-Date -Format yyyyMMddHHmmss).graphify"
                    Copy-Item -LiteralPath $memory -Destination $backup
                    Write-Log "backup: $backup"
                }
            }
            & graphify install --platform $target | Out-Host
            if ($LASTEXITCODE -eq 0) { Write-Log "${target}: skill installed" }
            else { Write-Problem "${target}: run: graphify install --platform $target"; $failed += "graphify-$target" }
        }
    }
    $ErrorActionPreference = "Stop"

    if ($failed) { throw "finished with problems: $($failed -join ', '). Fix the messages above and run this again; finished parts are skipped." }
    Write-Step "Done. Open a new terminal and start with: herdr"
}
