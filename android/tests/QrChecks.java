// Run with the release Kotlin classes, ZXing Core and Kotlin stdlib on the classpath.
import com.google.zxing.BarcodeFormat;
import com.google.zxing.qrcode.QRCodeWriter;
import net.stealthsurf.wisp.SubscriptionQrKt;

class QrChecks {
    public static void main(String[] args) throws Exception {
        String url = "https://example.org/subscription?token=demo";
        int size = 512;
        var qr = new QRCodeWriter().encode(url, BarcodeFormat.QR_CODE, size, size);
        int[] pixels = new int[size * size];
        for (boolean invert : new boolean[]{false, true}) {
            for (int i = 0; i < pixels.length; i++) {
                pixels[i] = qr.get(i % size, i / size) ^ invert ? 0xff000000 : 0xffffffff;
            }
            if (!url.equals(SubscriptionQrKt.readQr(size, size, pixels))) throw new AssertionError();
        }
        try {
            SubscriptionQrKt.readQr(size, size, new int[pixels.length]);
            throw new AssertionError("Blank image accepted");
        } catch (IllegalStateException expected) {}
        System.out.println("QR checks passed");
    }
}
