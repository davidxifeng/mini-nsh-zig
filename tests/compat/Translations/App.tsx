import { locale, mount, Text, View } from "nsh";
import { t, setLocale, availableLocales, addTranslations } from "nsh/i18n";
let errors = 0;
try { setLocale("1"); } catch (e) { if (e instanceof RangeError) errors++; }
try { addTranslations({ en: { greet: "changed" }, de: { bad: 1 as any } }); }
catch (e) { if (e instanceof TypeError) errors++; }
availableLocales().pop();
mount(() => <View>
  <Text>{errors} {locale()} {t("greet", { name: "Ada" })} {availableLocales().join("/")}</Text>
  <Text>{t("greet", { locale: "fr", name: "Bob" })}</Text>
  <Text onPress={() => setLocale("ZH_hant_tw")}>Chinese</Text>
  <Text onPress={() => setLocale(null)}>Reset</Text>
  <Text onPress={() => addTranslations({ fr: { greet: "Bonjour %{name}" } })}>Add</Text>
</View>);
