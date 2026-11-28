# A disposable desktop target for verifying input sent through the Android client.
# Close this window to finish. Logs are kept inside android/test-output.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$output = Join-Path $PSScriptRoot 'test-output'
New-Item -ItemType Directory $output -Force | Out-Null
$script:log = Join-Path $output ("input-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$form = New-Object System.Windows.Forms.Form
$form.Text = 'RustDesk Android input test'
$form.Size = New-Object System.Drawing.Size(720, 480)
$form.StartPosition = 'CenterScreen'
$form.KeyPreview = $true
$heading = New-Object System.Windows.Forms.Label
$heading.Text = "Remote input test`r`nClick below and type ANDROID-TEST. Try Ctrl+A, right click and scrolling."
$heading.Dock = 'Top'
$heading.Height = 65
$heading.Font = New-Object System.Drawing.Font('Segoe UI', 12)
$text = New-Object System.Windows.Forms.TextBox
$text.Multiline = $true
$text.Dock = 'Fill'
$text.ScrollBars = 'Vertical'
$text.Font = New-Object System.Drawing.Font('Consolas', 18)
$form.Controls.Add($text)
$form.Controls.Add($heading)
function Record-Input([string]$eventText) {
    Add-Content -LiteralPath $script:log -Value ("{0:o} {1}" -f (Get-Date), $eventText)
}
$form.Add_KeyDown({ Record-Input "KEY_DOWN $($_.KeyData)" })
$form.Add_KeyUp({ Record-Input "KEY_UP $($_.KeyData)" })
$text.Add_TextChanged({ Record-Input "TEXT $($text.Text.Replace("`r", '\r').Replace("`n", '\n'))" })
$text.Add_MouseDown({ Record-Input "MOUSE_DOWN $($_.Button) $($_.X),$($_.Y)" })
$text.Add_MouseUp({ Record-Input "MOUSE_UP $($_.Button) $($_.X),$($_.Y)" })
$text.Add_MouseWheel({ Record-Input "WHEEL $($_.Delta)" })
$form.Add_Shown({ $text.Focus() })
Record-Input 'START'
[System.Windows.Forms.Application]::Run($form)
Record-Input 'END'
$form.Dispose()
Write-Host "Input log: $script:log"
