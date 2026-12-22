# Builds the Landscape C++ core. Close the Godot editor first: Windows locks a loaded DLL.
param([ValidateSet('debug', 'release', 'both')][string]$Target = 'both', [string]$OutDir = "$PSScriptRoot/bin")
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$targets = if ($Target -eq 'both') { @('debug', 'release') } else { @($Target) }

foreach ($t in $targets) {
	$dll = Join-Path $OutDir "landscape.windows.template_$t.x86_64.dll"
	if (Test-Path $dll) {
		try { [IO.File]::Open($dll, 'Open', 'ReadWrite', 'None').Close() }
		catch { Write-Host "Close the Godot editor: $dll is locked" -ForegroundColor Red; exit 1 }
	}
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { Write-Host 'No Visual Studio C++ build tools found.' -ForegroundColor Red; exit 1 }
Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null

Push-Location (Join-Path $root 'src')
try {
	foreach ($t in $targets) {
		python -m SCons platform=windows arch=x86_64 "target=template_$t" api_version=4.8 "outdir=$OutDir" "-j$([Environment]::ProcessorCount)"
		if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
	}
}
finally { Pop-Location }
