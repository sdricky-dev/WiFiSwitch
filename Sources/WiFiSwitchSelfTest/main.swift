import Foundation

let tests = allSelfTests()
let started = Date()
print("WiFiSwitch 自检：共 \(tests.count) 项")

for (_, test) in tests {
    do {
        try test()
    } catch {
        print("FAIL 无法启动测试：\(error)")
        exit(1)
    }
}

let elapsed = Date().timeIntervalSince(started)
print("")
print("通过 \(selfTestPassed) 项，失败 \(selfTestFailures.count) 项，用时 \(String(format: "%.2f", elapsed)) 秒。")
if !selfTestFailures.isEmpty {
    print("")
    for failure in selfTestFailures {
        print("FAIL \(failure)")
    }
    exit(1)
}
print("全部通过。")
