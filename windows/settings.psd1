# Windows app settings that windows/settings.ps1 restores and captures.
#
# Repo     Path in this repo (a file, or a folder when Include is set).
# Windows  Path on Windows. Environment variables such as %APPDATA% are expanded.
# Include  For folders: file patterns to copy, searched recursively.
# Exclude  For folders: folder or file names to skip (wildcards allowed), such
#          as log folders or files that hold machine state.
# Mode     Sync (default): restore replaces the Windows file, capture copies it back.
#          Seed: restore copies only when the Windows file is missing, capture
#          skips it. Use Seed for apps that rewrite their own file with
#          machine-specific state.
@{
  Apps = @(
    @{
      Name    = 'Windows Terminal'
      Repo    = 'windows\terminal\settings.json'
      Windows = '%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
    }
    @{
      Name    = 'PowerToys'
      Repo    = 'windows\powertoys'
      Windows = '%LOCALAPPDATA%\Microsoft\PowerToys'
      Include = @('*.json')
      Exclude = @(
        'Logs', 'Updates'
        # Per-machine pairing; its SecurityKey is a secret the capture check misses.
        'MouseWithoutBorders'
        # Its template path names this machine's user folder.
        'NewPlus'
        # Machine state, not settings: update checks, first-run and telemetry
        # flags, window positions, log level, last-run data, and layouts tied
        # to this machine's monitor IDs.
        'UpdateState.json', 'last_version_run.json', 'oobe_settings.json'
        'settings-telemetry.json', 'settings-placement.json', 'log_settings.json'
        '*-last-run-data.json', 'applied-layouts.json'
      )
    }
    # Zed reads %APPDATA%\Zed on Windows. These files are shared with macOS.
    @{
      Name    = 'Zed settings'
      Repo    = '.config\zed\settings.json'
      Windows = '%APPDATA%\Zed\settings.json'
    }
    @{
      Name    = 'Zed keymap'
      Repo    = '.config\zed\keymap.json'
      Windows = '%APPDATA%\Zed\keymap.json'
    }
    # OpenLogi records each machine's devices and receivers in this file, so
    # Windows gets a first copy only and never writes back to the macOS config.
    @{
      Name    = 'OpenLogi'
      Repo    = '.config\openlogi\config.toml'
      Windows = '%USERPROFILE%\.config\openlogi\config.toml'
      Mode    = 'Seed'
    }
  )
}
