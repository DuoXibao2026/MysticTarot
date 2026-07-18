$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Port = 8787

function Get-FreePort {
    param([int]$StartPort)
    for ($p = $StartPort; $p -lt ($StartPort + 40); $p++) {
        $probe = $null
        try {
            $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $p)
            $probe.Start()
            $probe.Stop()
            return $p
        } catch {
            if ($probe) { $probe.Stop() }
        }
    }
    throw "没有找到可用端口，请关闭占用本地端口的软件后重试。"
}

function Get-ContentType {
    param([string]$Path)
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    switch ($ext) {
        ".html" { "text/html; charset=utf-8" }
        ".htm"  { "text/html; charset=utf-8" }
        ".css"  { "text/css; charset=utf-8" }
        ".js"   { "application/javascript; charset=utf-8" }
        ".json" { "application/json; charset=utf-8" }
        ".png"  { "image/png" }
        ".jpg"  { "image/jpeg" }
        ".jpeg" { "image/jpeg" }
        ".gif"  { "image/gif" }
        ".svg"  { "image/svg+xml" }
        ".webp" { "image/webp" }
        ".wasm" { "application/wasm" }
        default { "application/octet-stream" }
    }
}

function Write-Response {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$Status,
        [string]$StatusText,
        [byte[]]$Body,
        [string]$ContentType
    )
    $header = "HTTP/1.1 $Status $StatusText`r`nContent-Type: $ContentType`r`nContent-Length: $($Body.Length)`r`nConnection: close`r`nCache-Control: no-store`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::UTF8.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($Body.Length -gt 0) {
        $Stream.Write($Body, 0, $Body.Length)
    }
}

$Port = Get-FreePort -StartPort $Port
$Listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$Listener.Start()

$Url = "http://127.0.0.1:$Port/index.html"
Write-Host ""
Write-Host "灵视塔罗已启动：" -ForegroundColor Yellow
Write-Host $Url -ForegroundColor Cyan
Write-Host ""
Write-Host "请保持这个窗口打开。关闭窗口后，网页服务会停止。"
Write-Host "如果浏览器没有自动打开，请复制上面的网址到浏览器。"
Write-Host ""
Start-Process $Url

try {
    while ($true) {
        $client = $Listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $buffer = New-Object byte[] 8192
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) {
                $client.Close()
                continue
            }

            $request = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
            $firstLine = ($request -split "`r?`n")[0]
            $parts = $firstLine -split " "
            if ($parts.Length -lt 2) {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Bad Request")
                Write-Response -Stream $stream -Status 400 -StatusText "Bad Request" -Body $body -ContentType "text/plain; charset=utf-8"
                $client.Close()
                continue
            }

            $path = $parts[1].Split("?")[0]
            if ($path -eq "/") { $path = "/index.html" }
            $path = [System.Uri]::UnescapeDataString($path).TrimStart("/")
            $path = $path -replace "/", [System.IO.Path]::DirectorySeparatorChar

            $fullPath = [System.IO.Path]::GetFullPath((Join-Path $Root $path))
            if (-not $fullPath.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase)) {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Forbidden")
                Write-Response -Stream $stream -Status 403 -StatusText "Forbidden" -Body $body -ContentType "text/plain; charset=utf-8"
                $client.Close()
                continue
            }

            if (-not [System.IO.File]::Exists($fullPath)) {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Not Found")
                Write-Response -Stream $stream -Status 404 -StatusText "Not Found" -Body $body -ContentType "text/plain; charset=utf-8"
                $client.Close()
                continue
            }

            $bytes = [System.IO.File]::ReadAllBytes($fullPath)
            Write-Response -Stream $stream -Status 200 -StatusText "OK" -Body $bytes -ContentType (Get-ContentType -Path $fullPath)
        } catch {
            try {
                $body = [System.Text.Encoding]::UTF8.GetBytes("Server Error")
                Write-Response -Stream $stream -Status 500 -StatusText "Server Error" -Body $body -ContentType "text/plain; charset=utf-8"
            } catch {}
        } finally {
            $client.Close()
        }
    }
} finally {
    $Listener.Stop()
}
