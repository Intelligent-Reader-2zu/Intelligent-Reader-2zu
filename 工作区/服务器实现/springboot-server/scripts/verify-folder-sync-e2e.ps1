[CmdletBinding()]
param(
    [string]$DjangoBaseUrl = "http://127.0.0.1:8000",
    [string]$SpringBootBaseUrl = "http://127.0.0.1:8001"
)

$ErrorActionPreference = "Stop"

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

function Invoke-JsonRequest {
    param(
        [ValidateSet("Get", "Post")]
        [string]$Method,
        [string]$Uri,
        [AllowNull()][object]$Body,
        [AllowNull()][string]$AccessToken
    )

    $headers = @{}
    if (-not [string]::IsNullOrWhiteSpace($AccessToken)) {
        $headers.Authorization = "Bearer $AccessToken"
    }
    $parameters = @{
        Method = $Method
        Uri = $Uri
        Headers = $headers
        TimeoutSec = 20
    }
    if ($null -ne $Body) {
        $parameters.ContentType = "application/json"
        $parameters.Body = ConvertTo-Json -InputObject $Body -Depth 30 -Compress
    }
    Invoke-RestMethod @parameters
}

function Assert-PullPagesEqual {
    param(
        [string]$BaseUrl,
        [string]$AccessToken,
        [long]$Cursor,
        [int]$Limit,
        [object]$Expected
    )

    $uri = "{0}/api/v1/sync/pull/?cursor={1}&limit={2}" -f `
        $BaseUrl.TrimEnd("/"), $Cursor, $Limit
    $actual = Invoke-JsonRequest `
        -Method Get `
        -Uri $uri `
        -Body $null `
        -AccessToken $AccessToken
    if ((Get-CanonicalJson -Value $actual) -cne (Get-CanonicalJson -Value $Expected)) {
        throw "Django and Spring Boot pull responses differ at cursor=$Cursor."
    }
    return $actual
}

function Assert-Equal {
    param(
        [AllowNull()][object]$Actual,
        [AllowNull()][object]$Expected,
        [string]$Message
    )

    if ($Actual -cne $Expected) {
        throw "$Message Expected '$Expected', received '$Actual'."
    }
}

$django = $DjangoBaseUrl.TrimEnd("/")
$spring = $SpringBootBaseUrl.TrimEnd("/")

foreach ($base in @($django, $spring)) {
    $health = Invoke-JsonRequest `
        -Method Get `
        -Uri "$base/api/v1/health/" `
        -Body $null `
        -AccessToken $null
    Assert-Equal -Actual $health.status -Expected "ok" -Message "Service health check failed."
    Assert-Equal -Actual $health.database -Expected "ok" -Message "Database health check failed."
}

$suffix = ([guid]::NewGuid().ToString("N")).Substring(0, 16)
$username = "e2e_folder_$suffix"
$email = "$username@example.com"
$password = "T3!mp-Run-K9xP4#dR"
$registration = Invoke-JsonRequest `
    -Method Post `
    -Uri "$django/api/v1/auth/register/" `
    -Body @{ username = $username; email = $email; password = $password } `
    -AccessToken $null
if ([string]::IsNullOrWhiteSpace($registration.id)) {
    throw "Django did not return the newly registered end-to-end test account."
}

$tokenResponse = Invoke-JsonRequest `
    -Method Post `
    -Uri "$django/api/v1/auth/token/" `
    -Body @{ username = $username; password = $password } `
    -AccessToken $null
$accessToken = $tokenResponse.access
if ([string]::IsNullOrWhiteSpace($accessToken)) {
    throw "Django login did not return an access token."
}
$djangoAccount = Invoke-JsonRequest `
    -Method Get `
    -Uri "$django/api/v1/auth/me/" `
    -Body $null `
    -AccessToken $accessToken
$springAccount = Invoke-JsonRequest `
    -Method Get `
    -Uri "$spring/api/v1/auth/me/" `
    -Body $null `
    -AccessToken $accessToken
Assert-Equal -Actual $djangoAccount.id -Expected $registration.id -Message "Django token resolved to another account."
Assert-Equal -Actual $springAccount.id -Expected $registration.id -Message "Spring Boot did not accept the Django access token."

$rootId = [guid]::NewGuid().ToString()
$childId = [guid]::NewGuid().ToString()
$noteId = [guid]::NewGuid().ToString()
$now = [DateTime]::UtcNow.ToString("o")
$operations = @(
    @{
        operation_id = [guid]::NewGuid().ToString()
        type = "folder.upsert"
        folder_id = $rootId
        name = "E2E root $suffix"
        parent_folder_id = $null
    },
    @{
        operation_id = [guid]::NewGuid().ToString()
        type = "folder.upsert"
        folder_id = $childId
        name = "E2E child $suffix"
        parent_folder_id = $rootId
    },
    @{
        operation_id = [guid]::NewGuid().ToString()
        type = "note.upsert"
        note_id = $noteId
        title = "E2E note $suffix"
        document_id = $null
        version_id = $null
        content_format = "markdown"
        content_markdown = "# E2E note`n`nSynthetic cross-service verification."
        base_revision = 0
        client_updated_at = $now
        anchor = $null
    },
    @{
        operation_id = [guid]::NewGuid().ToString()
        type = "membership.set"
        note_id = $noteId
        folder_id = $childId
    }
)
$pushUri = "$django/api/v1/sync/push/"
$pushBody = @{ operations = $operations }
$pushResponse = Invoke-JsonRequest `
    -Method Post `
    -Uri $pushUri `
    -Body $pushBody `
    -AccessToken $accessToken
if (@($pushResponse.results).Count -ne 4) {
    throw "Django push did not return one result for each test operation."
}
foreach ($result in $pushResponse.results) {
    Assert-Equal -Actual $result.status -Expected "applied" -Message "Django did not apply a test operation."
    Assert-Equal -Actual $result.replayed -Expected $false -Message "A new test operation was unexpectedly replayed."
}

$replayResponse = Invoke-JsonRequest `
    -Method Post `
    -Uri $pushUri `
    -Body $pushBody `
    -AccessToken $accessToken
foreach ($result in $replayResponse.results) {
    Assert-Equal -Actual $result.replayed -Expected $true -Message "Django operation replay was not idempotent."
}

$firstDjangoPage = Invoke-JsonRequest `
    -Method Get `
    -Uri "$django/api/v1/sync/pull/?cursor=0&limit=2" `
    -Body $null `
    -AccessToken $accessToken
$firstPage = Assert-PullPagesEqual `
    -BaseUrl $spring `
    -AccessToken $accessToken `
    -Cursor 0 `
    -Limit 2 `
    -Expected $firstDjangoPage
Assert-Equal -Actual $firstPage.next_cursor -Expected 2 -Message "First page cursor is incorrect."
Assert-Equal -Actual $firstPage.has_more -Expected $true -Message "First page should advertise another page."

$secondDjangoPage = Invoke-JsonRequest `
    -Method Get `
    -Uri "$django/api/v1/sync/pull/?cursor=2&limit=2" `
    -Body $null `
    -AccessToken $accessToken
$secondPage = Assert-PullPagesEqual `
    -BaseUrl $spring `
    -AccessToken $accessToken `
    -Cursor 2 `
    -Limit 2 `
    -Expected $secondDjangoPage
Assert-Equal -Actual $secondPage.next_cursor -Expected 4 -Message "Final page cursor is incorrect."
Assert-Equal -Actual $secondPage.has_more -Expected $false -Message "Final page should not advertise more changes."

$allChanges = @($firstPage.changes) + @($secondPage.changes)
Assert-Equal -Actual $allChanges.Count -Expected 4 -Message "Unexpected number of synchronized changes."
Assert-Equal -Actual $allChanges[0].entity_type -Expected "folder" -Message "Root folder event is missing."
Assert-Equal -Actual $allChanges[0].data.parent_folder_id -Expected $null -Message "Root folder parent should be null."
Assert-Equal -Actual $allChanges[1].entity_type -Expected "folder" -Message "Child folder event is missing."
Assert-Equal -Actual $allChanges[1].data.parent_folder_id -Expected $rootId -Message "Child folder parent is incorrect."
Assert-Equal -Actual $allChanges[2].entity_type -Expected "note" -Message "Note event is missing."
Assert-Equal -Actual $allChanges[2].data.note_id -Expected $noteId -Message "Pulled note ID is incorrect."
Assert-Equal -Actual $allChanges[3].entity_type -Expected "membership" -Message "Membership event is missing."
Assert-Equal -Actual $allChanges[3].data.folder_id -Expected $childId -Message "Pulled note folder is incorrect."

$springPushStatus = $null
try {
    $null = Invoke-JsonRequest `
        -Method Post `
        -Uri "$spring/api/v1/sync/push/" `
        -Body $pushBody `
        -AccessToken $accessToken
} catch {
    if ($null -ne $_.Exception.Response) {
        $springPushStatus = [int]$_.Exception.Response.StatusCode
    }
}
Assert-Equal -Actual $springPushStatus -Expected 403 -Message "Spring Boot must reject sync writes."

$afterRejectedWrite = Invoke-JsonRequest `
    -Method Get `
    -Uri "$spring/api/v1/sync/pull/?cursor=0&limit=10" `
    -Body $null `
    -AccessToken $accessToken
$beforeRejectedWrite = Invoke-JsonRequest `
    -Method Get `
    -Uri "$django/api/v1/sync/pull/?cursor=0&limit=10" `
    -Body $null `
    -AccessToken $accessToken
if ((Get-CanonicalJson -Value $afterRejectedWrite) -cne `
    (Get-CanonicalJson -Value $beforeRejectedWrite)) {
    throw "Spring Boot pull changed after its rejected write request."
}

Write-Output "PASS: Django registered/authenticated an isolated test account and applied folder, note, and membership writes."
Write-Output "PASS: Django and Spring Boot returned identical two-page pulls with cursor progression 0 -> 2 -> 4."
Write-Output "PASS: replayed operations were idempotent and Spring Boot rejected sync writes with HTTP 403."
Write-Output "Synthetic test account retained for audit: $username"
