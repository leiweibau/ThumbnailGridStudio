param(
    [string]$Cli = "$PSScriptRoot\ThumbnailGridStudio.Cli\bin\Release\net10.0-windows10.0.19041.0\ThumbnailGridStudio-cli.exe"
)
$ErrorActionPreference = 'Stop'
$locales = [ordered]@{
    en='en_US'; de='de_DE'; fr='fr_FR'; es='es_ES'; pt='pt_BR'; tr='tr_TR'
    ru='ru_RU'; ar='ar_SA'; bn='bn_BD'; hi='hi_IN'; ja='ja_JP'; ko='ko_KR'; 'zh-Hans'='zh_CN'
}
function Read-Translations($language) {
    Get-Content -Raw -Encoding UTF8 "$PSScriptRoot\Localization\$language.json" | ConvertFrom-Json
}
function Test-CliText($arguments, $expected, $exitCode, $locale, $messages='fr_FR', $lang='de_DE') {
    $start = [Diagnostics.ProcessStartInfo]::new($Cli, $arguments)
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    $start.EnvironmentVariables['LC_ALL'] = $locale
    $start.EnvironmentVariables['LC_MESSAGES'] = $messages
    $start.EnvironmentVariables['LANG'] = $lang
    $process = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $actual = if ($exitCode -eq 0) { $stdout.Result } else { $stderr.Result }
        if ($process.ExitCode -ne $exitCode -or !$actual.Contains($expected)) {
            throw "$locale $arguments expected $expected, got $actual"
        }
    } finally { $process.Dispose() }
}
$reference = Read-Translations 'en'
$keys = $reference.PSObject.Properties.Name
foreach ($language in $locales.Keys) {
    $table = Read-Translations $language
    if (Compare-Object $keys $table.PSObject.Properties.Name -CaseSensitive) { throw "$language keys" }
    foreach ($key in $keys) {
        $pattern = '\{[0-9]+(:[^}]+)?\}'
        $expected = [regex]::Matches($reference.$key, $pattern).Value | Sort-Object
        $actual = [regex]::Matches($table.$key, $pattern).Value | Sort-Object
        if ([string]::IsNullOrWhiteSpace($table.$key) -or "$expected" -cne "$actual") {
            throw "$language $key"
        }
    }
    $locale = $locales[$language] + '.UTF-8'
    Test-CliText '--help' $table.'cli.help.usage' 0 $locale
    Test-CliText '--input' ($table.'cli.error.missing_value' -f '--input') 2 $locale
}
foreach ($locale in 'sv_SE','C','POSIX') { Test-CliText '--help' $reference.'cli.help.usage' 0 $locale }
Test-CliText '--help' (Read-Translations 'fr').'cli.help.usage' 0 ''
Test-CliText '--help' (Read-Translations 'de').'cli.help.usage' 0 '' ''
Write-Output "Passed $($locales.Count) languages, $($keys.Count) keys and CLI locale precedence checks."
