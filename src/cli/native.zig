const nsh = @import("nsh");

comptime {
    nsh.module("app/native", struct {
        pub fn increment(value: f64) f64 {
            return value + 1;
        }
    });
}
