#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Tests de CONTRAT sur PnP.PowerShell.

    Ils ne touchent aucun tenant : ils interrogent le module déjà exigé en
    RequiredModules. Leur raison d'être est qu'une phrase de documentation ne
    protège de rien. Quatre règles d'appel ont coûté une session entière de
    diagnostic — elles deviennent ici des assertions exécutables, qui échoueront
    le jour où une version de PnP change la donne.
#>

BeforeAll {
    Import-Module PnP.PowerShell -ErrorAction Stop
    $script:CopyFile = Get-Command Copy-PnPFile -ErrorAction Stop
    $script:CopyFolder = Get-Command Copy-PnPFolder -ErrorAction Stop
}

Describe 'Contrat PnP — confirmation des cmdlets de copie' {

    It '<Name> ne déclare PAS SupportsShouldProcess' -ForEach @(
        @{ Name = 'Copy-PnPFile' }, @{ Name = 'Copy-PnPFolder' }
    ) {
        # Conséquence directe : -Confirm:$false n'a aucun effet sur ces cmdlets.
        # Leur confirmation passe par ShouldContinue, que seul -Force supprime.
        # Si cette assertion tombe un jour, la règle 3 de Transfer.ps1 doit être
        # relue avant de retirer -Force.
        (Get-Command $Name).Parameters.ContainsKey('Confirm') | Should -BeFalse
    }

    It '<Name> expose -Force' -ForEach @(
        @{ Name = 'Copy-PnPFile' }, @{ Name = 'Copy-PnPFolder' }
    ) {
        (Get-Command $Name).Parameters.ContainsKey('Force') | Should -BeTrue
    }

    It '<Name> expose -Overwrite, distinct de -Force' -ForEach @(
        @{ Name = 'Copy-PnPFile' }, @{ Name = 'Copy-PnPFolder' }
    ) {
        # -Force ne veut pas dire « écraser ». Confondre les deux ferait écraser
        # du contenu de destination en croyant seulement supprimer une invite.
        (Get-Command $Name).Parameters.ContainsKey('Overwrite') | Should -BeTrue
    }
}

Describe 'Contrat PnP — sémantique de -TargetUrl' {

    It 'Copy-PnPFile expose -TargetUrl' {
        $script:CopyFile.Parameters.ContainsKey('TargetUrl') | Should -BeTrue
    }

    It 'Copy-PnPFolder expose -Recurse, Copy-PnPFile non' {
        # La récursion n'a de sens que pour un dossier : poser -Recurse sur un
        # fichier est une erreur de paramètre, pas une option ignorée.
        $script:CopyFolder.Parameters.ContainsKey('Recurse') | Should -BeTrue
        $script:CopyFile.Parameters.ContainsKey('Recurse') | Should -BeFalse
    }

    It '<Name> expose -IgnoreVersionHistory, donc préserve les versions par défaut' -ForEach @(
        @{ Name = 'Copy-PnPFile' }, @{ Name = 'Copy-PnPFolder' }
    ) {
        # Le commutateur est inversé : son existence prouve que la préservation
        # est le comportement par défaut du service.
        (Get-Command $Name).Parameters.ContainsKey('IgnoreVersionHistory') | Should -BeTrue
    }
}

Describe 'Contrat PnP — cmdlets dont le moteur dépend' {

    It '<Name> est disponible' -ForEach @(
        @{ Name = 'Resolve-PnPFolder' }   # règle 2 : créer la cible avant la copie
        @{ Name = 'Get-PnPFolderItem' }   # énumération du pré-vol
        @{ Name = 'Get-PnPWeb' }          # racine du site, pour le site-relatif
        @{ Name = 'Set-PnPListItem' }     # application de la métadonnée
    ) {
        { Get-Command $Name -ErrorAction Stop } | Should -Not -Throw
    }

    It 'Get-PnPFolderItem attend un chemin SITE-relatif' {
        # -FolderSiteRelativeUrl, et non -FolderServerRelativeUrl : lui passer du
        # serveur-relatif ne lève rien et retourne zéro élément.
        (Get-Command Get-PnPFolderItem).Parameters.ContainsKey('FolderSiteRelativeUrl') | Should -BeTrue
    }

    It 'Resolve-PnPFolder attend lui aussi un chemin SITE-relatif' {
        (Get-Command Resolve-PnPFolder).Parameters.ContainsKey('SiteRelativePath') | Should -BeTrue
    }

    It 'Set-PnPListItem expose UpdateType, avec SystemUpdate' {
        # SystemUpdate écrit sans créer de version ni toucher Modified/Editor :
        # c'est ce qui rend la réapplication de métadonnée idempotente.
        $p = (Get-Command Set-PnPListItem).Parameters['UpdateType']
        $p | Should -Not -BeNullOrEmpty
        [enum]::GetNames($p.ParameterType) | Should -Contain 'SystemUpdate'
    }
}
