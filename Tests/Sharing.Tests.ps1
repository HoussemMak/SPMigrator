#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Les liens de partage ne se migrent pas : les travaux de copie ne les
    transportent pas, et rien dans PnP ne les rejoue. Aucune trace n'en existait
    dans le dépôt — ni dans la copie, ni dans le vérificateur.

    Ce qu'on peut faire vaut pourtant infiniment mieux que le silence : dire
    combien de liens seront rompus, et pour qui. « Voici les N liens et les M
    destinataires qui cesseront de fonctionner le jour J » est une phrase qu'un
    client contresigne avant. La même, découverte après, ressemble à une panne.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-Elem {
        param([string]$Url, [bool]$Folder = $false)
        [pscustomobject]@{ ServerRelativeUrl = $Url; IsFolder = $Folder; Name = ($Url -split '/')[-1] }
    }

    function New-Lien {
        param([string]$Scope = 'organization', [string[]]$Courriels = @())
        [pscustomobject]@{
            Link = [pscustomobject]@{ Scope = $Scope }
            GrantedToIdentitiesV2 = @($Courriels | ForEach-Object {
                    [pscustomobject]@{ User = [pscustomobject]@{ Email = $_; UserPrincipalName = $_ } }
                })
        }
    }
}

Describe 'Get-SPMSharingInventory — nommer ce qui sera rompu' {

    It 'compte les liens, les anonymes, et les destinataires distincts' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @(
                (New-Lien -Scope 'anonymous' -Courriels @('externe@autre.com'))
                (New-Lien -Scope 'organization' -Courriels @('anne@contoso.com'))
            )
        } -ParameterFilter { $Operation -eq 'Get-PnPFileSharingLink' }

        $r = & $script:Module { param($i) Get-SPMSharingInventory -Items $i -Connection 'CX' } `
        @((New-Elem '/sites/A/Documents/f.docx'))

        $r.Links | Should -Be 2
        $r.Shared | Should -Be 1
        # Un lien anonyme fonctionne sans authentification : sa rupture surprend
        # le plus, parce que personne ne sait qui s'en sert.
        $r.AnonymousLinks | Should -Be 1
        @($r.ExternalGuests).Count | Should -Be 2
    }

    It 'distingue « pas de partage » de « on n''a pas pu regarder »' {
        # Zéro lien et lecture impossible ne donnent pas la même phrase à faire
        # signer : les confondre ferait promettre ce qu'on n'a pas mesuré. Or
        # les deux reviennent à $null — seule l'exception les sépare.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { throw 'Access denied.' } `
            -ParameterFilter { $Operation -eq 'Get-PnPFileSharingLink' }

        $r = & $script:Module { param($i) Get-SPMSharingInventory -Items $i -Connection 'CX' } `
        @((New-Elem '/sites/A/Documents/f.docx'))

        $r.Shared | Should -Be 0
        $r.Unreadable | Should -Be 1
    }

    It 'ne compte pas comme partage un element sans lien' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -eq 'Get-PnPFileSharingLink' }

        $r = & $script:Module { param($i) Get-SPMSharingInventory -Items $i -Connection 'CX' } `
        @((New-Elem '/sites/A/Documents/f.docx'))

        $r.Shared | Should -Be 0
        $r.Unreadable | Should -Be 0
        $r.Links | Should -Be 0
    }

    It 'interroge les dossiers par la bonne cmdlet' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -eq 'Get-PnPFolderSharingLink' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -eq 'Get-PnPFileSharingLink' }

        & $script:Module { param($i) Get-SPMSharingInventory -Items $i -Connection 'CX' } `
        @((New-Elem '/sites/A/Documents/Equipe' -Folder $true)) | Out-Null

        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Operation -eq 'Get-PnPFolderSharingLink' }
        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 0 -Exactly `
            -ParameterFilter { $Operation -eq 'Get-PnPFileSharingLink' }
    }

    It 'annonce sa troncature au lieu de la taire' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -like 'Get-PnP*SharingLink' }

        $r = & $script:Module { param($i) Get-SPMSharingInventory -Items $i -Connection 'CX' -MaxItems 1 } `
        @((New-Elem '/sites/A/D/1.docx'), (New-Elem '/sites/A/D/2.docx'))

        $r.Inspected | Should -Be 1
        $r.Truncated | Should -BeTrue
    }
}
