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
    spoolRecordTests,
    spoolRecordValidationTests,
    spoolRecordGoldenTests,
    tagServiceTests,
])
exit(exitCode)
