[CmdletBinding()]
param(
    [string]$DjangoBaseUrl = "http://127.0.0.1:8000",
    [string]$SpringBootBaseUrl = "http://127.0.0.1:8001",
    [long]$Cursor = 0,
    [ValidateRange(1, 500)]
    [int]$Limit = 100
)

$ErrorActionPreference = "Stop"

if ($Cursor -lt 0) {
    throw "Cursor must be non-negative."
}

$accessToken = $env:ACCESS_TOKEN
if ([string]::IsNullOrWhiteSpace($accessToken)) {
    $secureToken = Read-Host "Django access token" -AsSecureString
    if ($null -eq $secureToken -or $secureToken.Length -eq 0) {
        throw "A Django access token is required."
    }
    $tokenPointer = [IntPtr]::Zero
    try {
        $tokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
        $accessToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPointer)
    } finally {
        if ($tokenPointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPointer)
        }
        $secureToken.Dispose()
    }
}

function Get-CanonicalJson {
    param([AllowNull()][object]$Value)

    if ($null -eq $Value) {
        return "null"
    }

    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $parts = @()
        foreach ($property in ($Value.PSObject.Properties | Sort-Object Name -CaseSensitive)) {
            $name = ConvertTo-Json -InputObject $property.Name -Compress
            $parts += $name + ":" + (Get-CanonicalJson -Value $property.Value)
        }
        return "{" + ($parts -join ",") + "}"
    }

    if ($Value -is [System.Collections.IDictionary]) {
        $parts = @()
        foreach ($name in ($Value.Keys | Sort-Object -CaseSensitive)) {
            $encodedName = ConvertTo-Json -InputObject ([string]$name) -Compress
            $parts += $encodedName + ":" + (Get-CanonicalJson -Value $Value[$name])
        }
        return "{" + ($parts -join ",") + "}"
    }

    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        $parts = @()
        foreach ($item in $Value) {
            $parts += Get-CanonicalJson -Value $item
        }
        return "[" + ($parts -join ",") + "]"
    }

    return ConvertTo-Json -InputObject $Value -Compress -Depth 100
}

function Invoke-SyncPull {
    param([string]$BaseUrl)

    $base = $BaseUrl.TrimEnd("/")
    $uri = "$base/api/v1/sync/pull/?cursor=$Cursor&limit=$Limit"
    Invoke-RestMethod -Method Get `
        -Uri $uri `
        -Headers @{ Authorization = "Bearer $accessToken" } `
        -TimeoutSec 15
}

try {
    $djangoResponse = Invoke-SyncPull -BaseUrl $DjangoBaseUrl
    $springResponse = Invoke-SyncPull -BaseUrl $SpringBootBaseUrl
} catch {
    throw "Sync pull comparison request failed. Confirm both services and the local token are valid. $($_.Exception.Message)"
}

$djangoJson = Get-CanonicalJson -Value $djangoResponse
$springJson = Get-CanonicalJson -Value $springResponse
if ($djangoJson -cne $springJson) {
    throw "MISMATCH: Django and Spring Boot sync pull responses differ. Response bodies were withheld."
}

$changeCount = @($djangoResponse.changes).Count
Write-Output "MATCH: both read-only sync pull responses agree; cursor=$Cursor; limit=$Limit; changes=$changeCount."
