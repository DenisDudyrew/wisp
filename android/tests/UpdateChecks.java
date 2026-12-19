// Run with the compiled release classes and Kotlin stdlib on the classpath.
import net.stealthsurf.wisp.UpdatesKt;

class UpdateChecks {
    public static void main(String[] args) {
        for (String value : new String[]{"1.4.1", "1.10.0", "2.0.0"}) {
            if (!UpdatesKt.newerVersion(value, "1.4.0")) throw new AssertionError(value);
        }
        for (String value : new String[]{"1.4.0", "1.3.99", "0.12.0"}) {
            if (UpdatesKt.newerVersion(value, "1.4.0")) throw new AssertionError(value);
        }
        for (String value : new String[]{"1.5.0-rc", "1.5", "01.5.0", "../bad"}) {
            try {
                UpdatesKt.newerVersion(value, "1.4.0");
                throw new AssertionError(value);
            } catch (IllegalArgumentException expected) {}
        }
        System.out.println("10 Android version checks passed");
    }
}
