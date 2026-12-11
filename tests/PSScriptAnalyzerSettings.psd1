# PSScriptAnalyzer settings for scripts/ — gate for Windows PowerShell 5.1 and PowerShell 7 compatibility.
# CI fails on any finding from these rules.
@{
    IncludeRules = @(
        'PSUseCompatibleSyntax',
        'PSUseCompatibleCommands',
        'PSUseCompatibleTypes',
        'PSUseBOMForUnicodeEncodedFile',
        'PSAvoidAssignmentToAutomaticVariable',
        'PSAvoidOverwritingBuiltInCmdlets'
    )
    Rules = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }
        PSUseCompatibleCommands = @{
            Enable         = $true
            # Windows Server 2019 / 2016 with Windows PowerShell 5.1, and Windows Server 2019 with PowerShell 7.0
            TargetProfiles = @(
                'win-8_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework',
                'win-8_x64_10.0.14393.0_5.1.14393.2791_x64_4.0.30319.42000_framework',
                'win-8_x64_10.0.17763.0_7.0.0_x64_3.1.2_core'
            )
            # PKI module cmdlets: built into Windows PowerShell 5.1; PowerShell 7 loads them only through the
            # Windows PowerShell compatibility layer. Certificate work is documented as "run in Windows PowerShell 5.1"
            # (scripts/README.md), so these are accepted for the 7.0 profile only by name.
            IgnoreCommands = @('New-SelfSignedCertificate', 'Export-Certificate', 'Export-PfxCertificate', 'Import-Certificate')
        }
        PSUseCompatibleTypes = @{
            Enable         = $true
            TargetProfiles = @(
                'win-8_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework',
                'win-8_x64_10.0.14393.0_5.1.14393.2791_x64_4.0.30319.42000_framework',
                'win-8_x64_10.0.17763.0_7.0.0_x64_3.1.2_core'
            )
        }
    }
}
