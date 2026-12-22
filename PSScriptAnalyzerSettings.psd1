@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost',                       # interactive scripts report to the console
        'PSUseShouldProcessForStateChangingFunctions', # changes are journalled and reversible instead
        'PSUseSingularNouns',
        'PSAvoidUsingPositionalParameters',
        'PSReviewUnusedParameter'                      # false positives for script parameters used in functions
    )
}
