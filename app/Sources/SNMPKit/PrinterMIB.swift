import Foundation

public enum PrinterMIB {
    static let hr = OID([1, 3, 6, 1, 2, 1, 25, 3, 5, 1])
    static let prt = OID([1, 3, 6, 1, 2, 1, 43])

    public static let printerStatus = hr.appending(1, 1)
    public static let detectedErrorState = hr.appending(2, 1)
    public static let lifeCount = prt.appending(10, 2, 1, 4, 1, 1)

    public static let suppliesType = prt.appending(11, 1, 1, 5)
    public static let suppliesDescription = prt.appending(11, 1, 1, 6)
    public static let suppliesMax = prt.appending(11, 1, 1, 8)
    public static let suppliesLevel = prt.appending(11, 1, 1, 9)

    public static let inputCapacity = prt.appending(8, 2, 1, 9)
    public static let inputLevel = prt.appending(8, 2, 1, 10)
    public static let inputName = prt.appending(8, 2, 1, 13)
    public static let inputDescription = prt.appending(8, 2, 1, 18)

    public static let displayText = prt.appending(16, 5, 1, 2)

    public static let alertCode = prt.appending(18, 1, 1, 7)
    public static let alertDescription = prt.appending(18, 1, 1, 8)

    static let supplyToner = 3
    static let supplyWasteToner = 4
}
