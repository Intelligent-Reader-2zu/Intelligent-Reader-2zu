$ErrorActionPreference = 'Stop'
$django = 'http://127.0.0.1:18000'
$spring = 'http://127.0.0.1:18001'

foreach ($base in @($django, $spring)) {
    $health = Invoke-RestMethod "$base/api/v1/health/" -TimeoutSec 10
    if ($health.status -ne 'ok' -or $health.database -ne 'ok') {
        throw "Service or database is not ready at $base"
    }
}

# Only operate on the local preview stack, with a new test account per run.
$username = 'preview_' + [guid]::NewGuid().ToString('N').Substring(0, 12)
$password = 'P!' + [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
$registration = Invoke-RestMethod "$django/api/v1/auth/register/" -Method Post `
    -ContentType 'application/json' -TimeoutSec 10 `
    -Body (@{ username = $username; email = "$username@example.com"; password = $password } | ConvertTo-Json)
$token = Invoke-RestMethod "$django/api/v1/auth/token/" -Method Post `
    -ContentType 'application/json' -TimeoutSec 10 `
    -Body (@{ username = $username; password = $password } | ConvertTo-Json)
if (-not $token.access) {
    throw 'Django did not return an access token'
}

$headers = @{ Authorization = "Bearer $($token.access)" }
foreach ($base in @($django, $spring)) {
    $account = Invoke-RestMethod "$base/api/v1/auth/me/" -Headers $headers -TimeoutSec 10
    if (-not $registration.id -or $account.id -ne $registration.id -or $account.username -ne $username) {
        throw "Account identity mismatch at $base"
    }
}

$noteId = [guid]::NewGuid().ToString()
$markdown = '# Deployment preview note'
$operation = @{
    operation_id = [guid]::NewGuid().ToString()
    type = 'note.upsert'
    note_id = $noteId
    title = 'Preview note'
    content_format = 'markdown'
    content_markdown = $markdown
    base_revision = 0
    client_updated_at = [DateTime]::UtcNow.ToString('o')
    anchor = $null
}
$push = Invoke-RestMethod "$django/api/v1/sync/push/" -Method Post `
    -Headers $headers -ContentType 'application/json' -TimeoutSec 10 `
    -Body (@{ operations = @($operation) } | ConvertTo-Json -Depth 5)
if (@($push.results).Count -ne 1 -or $push.results[0].status -ne 'applied') {
    throw 'Django did not apply the preview note'
}
foreach ($base in @($django, $spring)) {
    $feed = Invoke-RestMethod "$base/api/v1/sync/pull/?cursor=0&limit=10" `
        -Headers $headers -TimeoutSec 10
    $notes = @($feed.changes | Where-Object {
        $_.entity_type -eq 'note' -and $_.data.note_id -eq $noteId
    })
    if ($notes.Count -ne 1 -or $notes[0].data.content_markdown -cne $markdown) {
        throw "Preview note mismatch at $base"
    }
}

Write-Output 'PASS: database health, shared JWT identity, and Django note write visible through both APIs.'
