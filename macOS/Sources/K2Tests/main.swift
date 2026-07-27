import Foundation

// Test entry point. Add new suites here.
let exitCode = TestDriver.run([
    // Reader / PC/SC layer
    hexTests,
    mifareKeyTests,
    cardTypeTests,
    mifareGeometryTests,
    mifareCardTests,
    apduResponseTests,

    // Tag codec
    crealityCryptoTests,
    spoolRecordTests,
    spoolRecordValidationTests,
    spoolRecordGoldenTests,
    tagServiceTests,

    // Material database
    materialDatabaseTests,
])
exit(exitCode)
