#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force

    # Les règles de validation sont internes : on les teste dans la portée du module.
    $script:Module = Get-Module SPMigrator
}

Describe 'Test-SPMItemName' {

    It 'accepte un nom valide' {
        & $script:Module { Test-SPMItemName -Name 'Rapport annuel 2026.docx' } | Should -BeNullOrEmpty
    }

    It 'refuse le caractère interdit <char>' -ForEach @(
        @{ char = '"' }, @{ char = '*' }, @{ char = ':' }, @{ char = '<' }
        @{ char = '>' }, @{ char = '?' }, @{ char = '/' }, @{ char = '\' }, @{ char = '|' }
    ) {
        $name = "fichier${char}test.docx"
        $result = & $script:Module { param($n) Test-SPMItemName -Name $n } $name
        $result | Should -Not -BeNullOrEmpty
        ($result -join ' ') | Should -Match 'Caractères interdits'
    }

    It 'refuse un nom qui se termine par un point' {
        $r = & $script:Module { Test-SPMItemName -Name 'dossier.' }
        ($r -join ' ') | Should -Match 'point'
    }

    It 'refuse les espaces en début ou fin' {
        $r = & $script:Module { Test-SPMItemName -Name ' fichier.docx' }
        ($r -join ' ') | Should -Match 'Espaces'
    }

    It 'refuse un nom réservé Windows' {
        $r = & $script:Module { Test-SPMItemName -Name 'CON.txt' }
        ($r -join ' ') | Should -Match 'réservé'
    }

    It 'refuse un fichier temporaire Office' {
        $r = & $script:Module { Test-SPMItemName -Name '~$rapport.docx' }
        ($r -join ' ') | Should -Match 'temporaire'
    }

    It 'refuse un segment de plus de 255 caractères' {
        $long = 'a' * 256
        $r = & $script:Module { param($n) Test-SPMItemName -Name $n } $long
        ($r -join ' ') | Should -Match 'trop long'
    }

    It 'refuse un nom vide' {
        $r = & $script:Module { Test-SPMItemName -Name '' }
        ($r -join ' ') | Should -Match 'vide'
    }
}

Describe 'Test-SPMUrlLength' {

    It 'accepte une URL courte' {
        $r = & $script:Module { Test-SPMUrlLength -ServerRelativeUrl '/sites/RH/Documents/note.docx' }
        $r.Ok | Should -BeTrue
        $r.Margin | Should -BeGreaterThan 0
    }

    It 'refuse une URL au-delà de 400 caractères' {
        $url = '/sites/RH/Documents/' + ('x' * 200) + '/' + ('y' * 200)
        $r = & $script:Module { param($u) Test-SPMUrlLength -ServerRelativeUrl $u } $url
        $r.Ok | Should -BeFalse
        $r.RecommendedFix | Should -Not -BeNullOrEmpty
    }

    It 'signale un segment de plus de 255 caractères même si le total tient' {
        $url = '/sites/A/' + ('z' * 260)
        $r = & $script:Module { param($u) Test-SPMUrlLength -ServerRelativeUrl $u } $url
        $r.Ok | Should -BeFalse
        $r.LongSegments.Count | Should -Be 1
    }

    It 'mesure la longueur décodée, pas encodée' {
        # %20 encodé = 3 caractères, décodé = 1 : c'est la forme décodée qui compte
        $r = & $script:Module { Test-SPMUrlLength -ServerRelativeUrl '/sites/A/mon%20fichier.docx' }
        $r.Length | Should -Be '/sites/A/mon fichier.docx'.Length
    }
}

Describe 'Test-SPMFileConstraint' {

    It 'refuse un fichier vide par défaut' {
        $r = & $script:Module { Test-SPMFileConstraint -Name 'vide.txt' -SizeBytes 0 }
        ($r -join ' ') | Should -Match '0 octet'
    }

    It 'accepte un fichier vide avec -AllowEmptyFile' {
        $r = & $script:Module { Test-SPMFileConstraint -Name 'vide.txt' -SizeBytes 0 -AllowEmptyFile }
        ($r -join ' ') | Should -Not -Match '0 octet'
    }

    It 'refuse une extension bloquée' {
        $r = & $script:Module { Test-SPMFileConstraint -Name 'archive.pst' -SizeBytes 100 -BlockedExtensions @('.pst') }
        ($r -join ' ') | Should -Match 'bloquée'
    }

    It 'signale un fichier extrait' {
        $r = & $script:Module { Test-SPMFileConstraint -Name 'doc.docx' -SizeBytes 100 -IsCheckedOut $true }
        ($r -join ' ') | Should -Match 'extrait'
    }

    It 'refuse un fichier au-delà de 250 Go' {
        $r = & $script:Module { Test-SPMFileConstraint -Name 'enorme.zip' -SizeBytes ([long]300GB) }
        ($r -join ' ') | Should -Match '250 Go'
    }
}

Describe 'Get-SPMSiteUrlFromResourceUrl' {

    It 'extrait le site depuis <sourceUrl>' -ForEach @(
        @{ sourceUrl = 'https://contoso.sharepoint.com/sites/RH/Documents/2026'; expected = 'https://contoso.sharepoint.com/sites/RH' }
        @{ sourceUrl = 'https://contoso.sharepoint.com/teams/Projet/Partage'; expected = 'https://contoso.sharepoint.com/teams/Projet' }
        @{ sourceUrl = 'https://contoso.sharepoint.com/sites/RH'; expected = 'https://contoso.sharepoint.com/sites/RH' }
        @{ sourceUrl = 'https://contoso.sharepoint.com/Documents partages'; expected = 'https://contoso.sharepoint.com' }
    ) {
        $r = & $script:Module { param($u) Get-SPMSiteUrlFromResourceUrl -Url $u } $sourceUrl
        $r | Should -Be $expected
    }
}
