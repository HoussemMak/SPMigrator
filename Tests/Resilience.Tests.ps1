#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
}

Describe 'Get-SPMRetryDecision' {

    Context 'Throttling SharePoint Online' {

        It 'retente sur HTTP 429' {
            $record = try { throw [System.Exception]::new('The remote server returned an error: (429) Too Many Requests.') } catch { $_ }
            $d = Get-SPMRetryDecision -ErrorRecord $record
            $d.ShouldRetry | Should -BeTrue
            $d.IsThrottle | Should -BeTrue
            $d.StatusCode | Should -Be 429
        }

        It 'retente quand le message évoque du throttling sans code HTTP' {
            $record = try { throw [System.Exception]::new('Request was throttled, please retry later.') } catch { $_ }
            $d = Get-SPMRetryDecision -ErrorRecord $record
            $d.ShouldRetry | Should -BeTrue
            $d.IsThrottle | Should -BeTrue
        }
    }

    Context 'Erreurs serveur transitoires' {

        It 'retente sur <code>' -ForEach @(
            @{ code = 502 }
            @{ code = 503 }
            @{ code = 504 }
        ) {
            $record = try { throw [System.Exception]::new("The remote server returned an error: ($code) Server Error.") } catch { $_ }
            $d = Get-SPMRetryDecision -ErrorRecord $record
            $d.ShouldRetry | Should -BeTrue
            $d.StatusCode | Should -Be $code
        }

        It 'retente sur une annulation de tâche (délai dépassé)' {
            $record = try { throw [System.Threading.Tasks.TaskCanceledException]::new('A task was canceled.') } catch { $_ }
            (Get-SPMRetryDecision -ErrorRecord $record).ShouldRetry | Should -BeTrue
        }

        It 'retente sur une erreur de socket' {
            $record = try { throw [System.Net.Sockets.SocketException]::new(10054) } catch { $_ }
            (Get-SPMRetryDecision -ErrorRecord $record).ShouldRetry | Should -BeTrue
        }
    }

    Context 'Erreurs définitives — ne doivent JAMAIS être retentées' {

        It 'ne retente pas sur <code>' -ForEach @(
            @{ code = 400 }
            @{ code = 401 }
            @{ code = 403 }
            @{ code = 404 }
            @{ code = 409 }
        ) {
            $record = try { throw [System.Exception]::new("Request failed. ($code) Denied.") } catch { $_ }
            $d = Get-SPMRetryDecision -ErrorRecord $record
            $d.ShouldRetry | Should -BeFalse
            $d.StatusCode | Should -Be $code
        }

        It 'traite un 403 accompagné d''un indice de throttling comme une limitation de débit' {
            $record = try { throw [System.Exception]::new('(403) Forbidden - request has been throttled.') } catch { $_ }
            $d = Get-SPMRetryDecision -ErrorRecord $record
            $d.ShouldRetry | Should -BeTrue
            $d.IsThrottle | Should -BeTrue
        }
    }
}

Describe 'Invoke-SPMWithRetry' {

    BeforeEach {
        Set-SPMConfiguration -MaxRetries 4 -BaseDelayMs 100 -MaxDelayMs 1000 -ConsoleOutput $false
        Get-SPMStatistics -Reset | Out-Null
    }

    It 'retourne la valeur du bloc quand il réussit du premier coup' {
        $result = Invoke-SPMWithRetry -Operation 'test' -ScriptBlock { 'valeur' }
        $result | Should -Be 'valeur'
        (Get-SPMStatistics).Retries | Should -Be 0
    }

    It 'retente puis réussit' {
        $script:attempts = 0
        $result = Invoke-SPMWithRetry -Operation 'test' -ScriptBlock {
            $script:attempts++
            if ($script:attempts -lt 3) { throw [System.Exception]::new('(429) Too Many Requests') }
            'ok'
        }
        $result | Should -Be 'ok'
        $script:attempts | Should -Be 3
        (Get-SPMStatistics).Retries | Should -Be 2
    }

    It 'abandonne immédiatement sur une erreur définitive' {
        $script:attempts = 0
        { Invoke-SPMWithRetry -Operation 'test' -ScriptBlock {
                $script:attempts++
                throw [System.Exception]::new('(404) Not Found')
            } } | Should -Throw
        $script:attempts | Should -Be 1
    }

    It 'cesse de retenter après MaxRetries' {
        $script:attempts = 0
        { Invoke-SPMWithRetry -Operation 'test' -MaxRetries 2 -ScriptBlock {
                $script:attempts++
                throw [System.Exception]::new('(503) Service Unavailable')
            } } | Should -Throw
        $script:attempts | Should -Be 3   # 1 tentative initiale + 2 reprises
    }

    It 'comptabilise les événements de throttling' {
        $script:attempts = 0
        $threw = $false
        try {
            Invoke-SPMWithRetry -Operation 'test' -MaxRetries 2 -ScriptBlock {
                $script:attempts++
                throw [System.Exception]::new('(429) Too Many Requests')
            }
        }
        catch {
            $threw = $true
        }
        $threw | Should -BeTrue
        (Get-SPMStatistics).ThrottleEvents | Should -Be 2
    }
}

Describe 'Get-SPMRetryAfterSeconds' {

    It 'lit un Retry-After numérique dans un dictionnaire' {
        $headers = @{ 'Retry-After' = '42' }
        Get-SPMRetryAfterSeconds -Headers $headers | Should -Be 42
    }

    It 'retourne 0 quand l''en-tête est absent' {
        Get-SPMRetryAfterSeconds -Headers @{ 'Content-Type' = 'application/json' } | Should -Be 0
    }
}
