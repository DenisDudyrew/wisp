// Run on a host JVM with release Kotlin classes, android.jar, Kotlin stdlib,
// JNA and the host build of wisp_core on jna.library.path. No network required.
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Base64;
import java.util.Map;
import net.stealthsurf.wisp.ProfilesKt;
import uniffi.wisp_core.Wisp_coreKt;

class SubscriptionImportChecks {
    public static void main(String[] args) throws Exception {
        var cases = Map.of("mihomo.yaml", 11, "sing-box.json", 13, "xray.json", 8);
        for (var entry : cases.entrySet()) {
            var bytes = Files.readAllBytes(Path.of("core/tests/subscriptions", entry.getKey()));
            for (var text : new String[]{new String(bytes, java.nio.charset.StandardCharsets.UTF_8),
                                         Base64.getEncoder().encodeToString(bytes)}) {
                var report = ProfilesKt.importProfiles(text, ProfilesKt.subscriptionUrl(text)).getReport();
                if (report.getConfigs().size() != entry.getValue()) throw new AssertionError(entry.getKey());
                for (var config : report.getConfigs()) {
                    if (!Wisp_coreKt.parseConfig(config.getRawUri()).getId().equals(config.getId()))
                        throw new AssertionError("Persisted URI changed identity");
                }
            }
            System.out.println("Kotlin import OK " + entry);
        }
    }
}
