import Foundation

// Test entry point. Add new suites here.
let exitCode = TestDriver.run([
    hexTests,
    mifareKeyTests,
    cardTypeTests,
    mifareGeometryTests,
    mifareCardTests,
    apduResponseTests,
    crealityCryptoTests,
    printerModelTests,
    sshInvocationTests,
    sshSecretHandlingTests,
    sshErrorClassificationTests,
    processRunnerTests,
    printerUploadTests,
    materialDatabaseDocumentTests,
    printerUpdateTests,
    crealityCloudTests,
    credentialStoreTests,
])
exit(exitCode)
