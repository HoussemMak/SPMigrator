@{
    # ------------------------------------------------------------------------
    # Règles PSScriptAnalyzer du projet
    #
    # Philosophie : aucune erreur tolérée, avertissements traités sauf ceux
    # explicitement justifiés ci-dessous. La CI échoue sur toute règle non exclue.
    # ------------------------------------------------------------------------

    Severity = @('Error', 'Warning')

    ExcludeRules = @(
        # Les scripts d'entrée sont des outils en ligne de commande : l'affichage
        # coloré à destination de l'opérateur est leur interface. Le code de la
        # bibliothèque (module SPMigrator) n'utilise pas Write-Host — il émet des
        # objets et passe par Write-Verbose/Write-Progress/Write-Information.
        'PSAvoidUsingWriteHost',

        # Noms pluriels volontaires et plus lisibles : Get-SPMStatistics,
        # Disconnect-SPMAllSites, Test-SPMPathExists, Get-SPMRetryAfterSeconds.
        'PSUseSingularNouns',

        # Les switches de discrimination de jeu de paramètres (-Interactive,
        # -DeviceLogin, -ManagedIdentity) sont consommés via
        # $PSCmdlet.ParameterSetName, ce que l'analyseur ne détecte pas.
        'PSReviewUnusedParameter',

        # Set-SPMConfiguration / Set-DocumentSetMetadata : le premier ne modifie
        # que l'état mémoire du module, le second est appelé depuis une fonction
        # qui porte déjà SupportsShouldProcess et hérite de $WhatIfPreference.
        'PSUseShouldProcessForStateChangingFunctions'
    )

    Rules = @{
        PSPlaceOpenBrace = @{
            Enable = $true
            OnSameLine = $true
            NewLineAfter = $true
            IgnoreOneLineBlock = $true
        }
        PSPlaceCloseBrace = @{
            Enable = $true
            NewLineAfter = $true
            IgnoreOneLineBlock = $true
            NoEmptyLineBefore = $false
        }
        PSUseConsistentIndentation = @{
            Enable = $true
            Kind = 'space'
            IndentationSize = 4
        }
        PSUseConsistentWhitespace = @{
            Enable = $true
            CheckOpenBrace = $true
            CheckOpenParen = $true
            CheckOperator = $false   # l'alignement des '=' en table de hachage est volontaire
            CheckSeparator = $true
        }
        PSUseCompatibleSyntax = @{
            # PnP.PowerShell 3.x impose PowerShell 7.4+ : on ne vise que 7.x.
            Enable = $true
            TargetVersions = @('7.4')
        }
    }
}
