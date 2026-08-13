#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le seul réglage repris d'une bibliothèque était le versionnage, et seulement
    quand la source l'avait actif. Une bibliothèque volontairement NON versionnée
    se retrouvait donc versionnée à destination par défaut du service, une
    extraction obligatoire disparaissait, une modération aussi — sans une ligne
    de rapport.

    Ces tests vérifient les PARAMÈTRES EFFECTIVEMENT PASSÉS à Set-PnPList, et le
    fait qu'une valeur fausse soit posée aussi explicitement qu'une valeur vraie.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    # Bibliothèque source telle que la rend Get-PnPList quand les propriétés
    # demandées ont bien été chargées.
    function New-FakeList {
        param(
            [bool]$EnableVersioning = $true,
            [bool]$EnableMinorVersions = $false,
            [int]$MajorVersionLimit = 500,
            [int]$MajorWithMinorVersionsLimit = 0,
            [string]$DraftVersionVisibility = 'Reader',
            [bool]$ForceCheckout = $false,
            [bool]$EnableModeration = $false
        )
        [pscustomobject]@{
            Title = 'Documents'
            EnableVersioning = $EnableVersioning
            EnableMinorVersions = $EnableMinorVersions
            MajorVersionLimit = $MajorVersionLimit
            MajorWithMinorVersionsLimit = $MajorWithMinorVersionsLimit
            DraftVersionVisibility = $DraftVersionVisibility
            ForceCheckout = $ForceCheckout
            EnableModeration = $EnableModeration
        }
    }
}

Describe 'Get-SPMListSetting — lire sans supposer' {

    It 'lit les sept réglages quand ils sont chargés' {
        $lu = & $script:Module { param($l) Get-SPMListSetting -List $l } (New-FakeList -ForceCheckout $true)

        $lu.Keys.Count | Should -Be 7
        $lu.ForceCheckout | Should -BeTrue
        $lu.EnableVersioning | Should -BeTrue
    }

    It 'rend $null — « inconnu » — sur une propriété NON initialisée, jamais faux' {
        # Une propriété CSOM non demandée LÈVE une exception à la lecture. La
        # confondre avec « faux » ferait désactiver à destination un réglage
        # actif à la source.
        $liste = New-FakeList
        $liste.PSObject.Properties.Remove('ForceCheckout')
        $liste | Add-Member -MemberType ScriptProperty -Name ForceCheckout -Value {
            throw 'The property or field has not been initialized.'
        }

        $lu = & $script:Module { param($l) Get-SPMListSetting -List $l } $liste

        $lu.ForceCheckout | Should -BeNullOrEmpty
        $lu.ContainsKey('ForceCheckout') | Should -BeTrue
    }
}

Describe 'Copy-SPMLibrarySetting — poser, même à faux, puis relire' {

    BeforeEach {
        Mock -ModuleName SPMigrator Set-PnPList { } -RemoveParameterType 'Connection'
        # La relecture passe par Get-PnPList -Includes, paramètre dynamique que
        # Pester ne reproduit pas : on intercepte à hauteur d'Invoke-SPMWithRetry.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            (New-FakeList)
        } -ParameterFilter { $Operation -like 'list/verify/*' }
    }

    It 'désactive explicitement le versionnage quand la source ne l''a pas' {
        $r = & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList -EnableVersioning $false -MajorVersionLimit 0)

        $r.Applied | Should -BeTrue
        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $EnableVersioning -eq $false }
    }

    It 'pose les sept réglages, pas le seul versionnage' {
        & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList -ForceCheckout $true -EnableModeration $true) | Out-Null

        # Les valeurs sont comparées une à une : sur un appel par éclatement
        # (@splat), $PSBoundParameters ne reflète pas les clés côté simulation.
        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 1 -Exactly -ParameterFilter {
            $EnableVersioning -eq $true -and $EnableMinorVersions -eq $false -and
            "$DraftVersionVisibility" -eq 'Reader' -and
            $ForceCheckout -eq $true -and $EnableModeration -eq $true
        }
    }

    It 'n''envoie pas une limite de versions nulle, que le service refuse' {
        & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList -MajorVersionLimit 0) | Out-Null

        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $null -eq $MajorVersions }
    }

    It 'envoie la limite de versions quand la source en a une' {
        & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList -MajorVersionLimit 42) | Out-Null

        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $MajorVersions -eq 42 }
    }

    It 'rapporte une divergence quand la relecture contredit ce qui a été posé' {
        # Le service accepte l'appel sans lever d'erreur, puis n'applique pas :
        # « Set-PnPList n'a pas échoué » ne prouve rien.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            (New-FakeList -ForceCheckout $false)
        } -ParameterFilter { $Operation -like 'list/verify/*' }

        $r = & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList -ForceCheckout $true)

        $r.Divergences.Count | Should -BeGreaterThan 0
        ($r.Divergences -join ' ') | Should -BeLike '*ForceCheckout*'
    }

    It 'signale « réglages posés mais NON vérifiés » quand la relecture échoue' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { $null } `
            -ParameterFilter { $Operation -like 'list/verify/*' }

        $r = & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Confirm:$false
        } (New-FakeList)

        ($r.Divergences -join ' ') | Should -BeLike '*NON vérifiés*'
    }

    It 'ne désactive PAS le versionnage d''une bibliothèque qui existait déjà' {
        # Le module s'interdit de vider une destination. Aligner à faux le
        # versionnage d'une bibliothèque préexistante exposerait son historique
        # à la purge : l'écart est inscrit, pas appliqué.
        $r = & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -Preexisting -Confirm:$false
        } (New-FakeList -EnableVersioning $false -MajorVersionLimit 0)

        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $null -eq $EnableVersioning }
        ($r.Divergences -join ' ') | Should -BeLike '*versionnage laissé tel quel*'
    }

    It 'n''écrit rien en simulation' {
        $r = & $script:Module { param($l)
            Copy-SPMLibrarySetting -LibraryTitle 'Documents' -SourceList $l `
                -DestinationConnection 'DST' -WhatIf
        } (New-FakeList)

        $r.Applied | Should -BeFalse
        Should -Invoke Set-PnPList -ModuleName SPMigrator -Times 0 -Exactly
    }
}
