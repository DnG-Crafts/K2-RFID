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
    colorTableTests,
    colorMatcherTests,
    colorHexTests,
    colorTableIntegrityTests,
])
exit(exitCode)
