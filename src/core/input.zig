//! Input metadata is sparse. Software keyboard hints survive in the shared
//! tree, but only editing options cross the macOS mount boundary.
const std = @import("std");
pub const Field = enum(u8) { keyboardType, returnKeyType, autoCapitalize, autoComplete, submitBehavior, masked, selectTextOnFocus, caret, selectedRange };
const Keyboard = enum { default, @"number-pad", @"decimal-pad", numeric, @"numbers-and-punctuation", @"email-address", @"phone-pad", url };
const Return = enum { default, done, go, next, search, send };
const Capitalize = enum { sentences, none, words, characters };
const Submit = enum { submit, blurAndSubmit, newline };
const Fill = enum {
    default,
    off,
    username,
    password,
    @"new-password",
    @"one-time-code",
    email,
    tel,
    name,
    @"given-name",
    @"family-name",
    @"additional-name",
    nickname,
    organization,
    @"street-address",
    @"address-line1",
    @"address-line2",
    @"address-level2",
    @"address-level1",
    @"postal-code",
    country,
    @"cc-number",
    @"cc-exp",
    @"cc-csc",
    @"cc-name",
    url,
    @"birthdate-full",
    fn parse(s: []const u8) Fill {
        const aliases = std.StaticStringMap(Fill).initComptime(.{
            .{ "none", .off },                                .{ "username-new", .username },                     .{ "current-password", .password },
            .{ "newPassword", .@"new-password" },             .{ "password-new", .@"new-password" },              .{ "oneTimeCode", .@"one-time-code" },
            .{ "sms-otp", .@"one-time-code" },                .{ "emailAddress", .email },                        .{ "telephoneNumber", .tel },
            .{ "tel-device", .tel },                          .{ "tel-national", .tel },                          .{ "tel-country-code", .tel },
            .{ "name-full", .name },                          .{ "givenName", .@"given-name" },                   .{ "familyName", .@"family-name" },
            .{ "middleName", .@"additional-name" },           .{ "name-given", .@"given-name" },                  .{ "name-family", .@"family-name" },
            .{ "name-middle", .@"additional-name" },          .{ "organizationName", .organization },             .{ "fullStreetAddress", .@"street-address" },
            .{ "postal-address", .@"street-address" },        .{ "streetAddressLine1", .@"address-line1" },       .{ "streetAddressLine2", .@"address-line2" },
            .{ "addressCity", .@"address-level2" },           .{ "postal-address-locality", .@"address-level2" }, .{ "addressState", .@"address-level1" },
            .{ "postal-address-region", .@"address-level1" }, .{ "postalCode", .@"postal-code" },                 .{ "countryName", .country },
            .{ "postal-address-country", .country },          .{ "creditCardNumber", .@"cc-number" },             .{ "creditCardExpiration", .@"cc-exp" },
            .{ "cc-exp-month", .@"cc-exp" },                  .{ "cc-exp-year", .@"cc-exp" },                     .{ "creditCardSecurityCode", .@"cc-csc" },
            .{ "creditCardName", .@"cc-name" },               .{ "URL", .url },                                   .{ "birthdate", .@"birthdate-full" },
            .{ "birthdate-day", .@"birthdate-full" },         .{ "birthdate-month", .@"birthdate-full" },         .{ "birthdate-year", .@"birthdate-full" },
        });
        return std.meta.stringToEnum(Fill, s) orelse aliases.get(s) orelse .default;
    }
};
pub const Update = struct { id: u32, field: Field, value: Config };
pub const Config = struct {
    keyboardType: Keyboard = .default,
    returnKeyType: Return = .default,
    autoCapitalize: Capitalize = .sentences,
    autoComplete: Fill = .default,
    submitBehavior: ?Submit = null,
    masked: bool = false,
    selectTextOnFocus: bool = false,
    caret: bool = true,
    selectedRange: ?struct { start: u32, end: u32 } = null,

    pub fn parse(field: Field, text: []const u8, flag: bool, start: u32, end: u32) Config {
        var c = Config{};
        switch (field) {
            .keyboardType => c.keyboardType = std.meta.stringToEnum(Keyboard, text) orelse .default,
            .returnKeyType => c.returnKeyType = std.meta.stringToEnum(Return, text) orelse .default,
            .autoCapitalize => c.autoCapitalize = std.meta.stringToEnum(Capitalize, text) orelse .sentences,
            .autoComplete => c.autoComplete = Fill.parse(text),
            .submitBehavior => c.submitBehavior = std.meta.stringToEnum(Submit, text),
            .selectedRange => if (flag) {
                c.selectedRange = .{ .start = start, .end = end };
            },
            inline .masked, .selectTextOnFocus, .caret => |k| @field(c, @tagName(k)) = flag,
        }
        return c;
    }
    pub fn set(c: *Config, u: Update) bool {
        switch (u.field) {
            inline else => |field| {
                const old = &@field(c, @tagName(field));
                const next = @field(u.value, @tagName(field));
                if (std.meta.eql(old.*, next)) return false;
                old.* = next;
                return true;
            },
        }
    }
    pub fn options(c: Config) u8 {
        return @as(u8, @intFromBool(c.masked)) | (@as(u8, @intFromBool(c.selectTextOnFocus)) << 1) |
            (@as(u8, @intFromBool(!c.caret)) << 2) | (@as(u8, @intFromBool(c.selectedRange != null)) << 3);
    }
};

test "keyboard and autofill hints normalize independently" {
    var c = Config{};
    try std.testing.expect(c.set(.{ .id = 2, .field = .autoComplete, .value = Config.parse(.autoComplete, "emailAddress", false, 0, 0) }));
    try std.testing.expect(!c.set(.{ .id = 2, .field = .autoComplete, .value = Config.parse(.autoComplete, "email", false, 0, 0) }));
    try std.testing.expectEqual(Fill.email, c.autoComplete);
    try std.testing.expectEqual(Fill.@"one-time-code", Fill.parse("sms-otp"));
    try std.testing.expectEqual(Keyboard.default, c.keyboardType);
}
