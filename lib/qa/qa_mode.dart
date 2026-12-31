/// Verdadero solo en compilaciones hechas con `--dart-define=RENSI_QA=true`
/// (la variante QA). Al ser constante, en la app real el compilador elimina
/// todo lo que cuelgue de `if (kRensiQa)`.
const bool kRensiQa = bool.fromEnvironment('RENSI_QA');

/// Commit con el que se compiló la variante QA (lo pone el guion de compilación).
const String kRensiQaBuild =
    String.fromEnvironment('RENSI_QA_BUILD', defaultValue: 'local');
