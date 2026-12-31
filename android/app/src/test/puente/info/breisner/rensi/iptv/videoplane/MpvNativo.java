package info.breisner.rensi.iptv.videoplane;

import android.view.Surface;
import java.lang.ref.WeakReference;
import java.util.Arrays;

/** Mismas firmas JNI que MpvNativo.kt, para ejercitar rensi_mpv.c en el equipo. */
public final class MpvNativo {
    private native boolean disponible();
    native long nuevaReferencia(Surface s);
    native void borrarReferencia(long ref);
    native int propiedad(long h, String n, String v);
    native byte[] leer(long h, String n);
    native int registro(long h, String nivel);
    native long crear();
    native int opcion(long h, String n, String v);
    native int inicializar(long h);
    native int observar(long h, String n);
    native int orden(long h, String[] a);
    native byte[] esperar(long h, double s);
    native void destruir(long h);

    static int mal = 0;

    static void es(String que, Object esperado, Object real) {
        boolean bien = esperado.equals(real);
        if (!bien) mal++;
        System.out.println((bien ? "ok    " : "FALLA ") + que + (bien ? "" : ": " + real));
    }

    String ev(long h) {
        byte[] b = esperar(h, 0);
        return b == null ? "nada" : new String(b).replace('\u001f', '|');
    }

    public static void main(String[] a) throws Exception {
        System.loadLibrary("rensi_mpv");
        MpvNativo m = new MpvNativo();
        es("resuelve libmpv", true, m.disponible());
        long h = m.crear();
        es("handle de 64 bits entero", 0x1234567890L, h);
        es("inicializa", 0, m.inicializar(h));
        es("propiedad", 0, m.propiedad(h, "título", "ñandú"));
        es("lee lo escrito", "ñandú", new String(m.leer(h, "título"), "UTF-8"));
        es("devuelve el error de mpv", -8, m.propiedad(h, "mala", "x"));
        es("opción", 0, m.opcion(h, "vo", "null"));
        es("propiedad ausente", true, m.leer(h, "nada") == null);
        es("texto que no es UTF-8", true, Arrays.equals(new byte[] {-1, -2, -128, 'z'}, m.leer(h, "roto")));
        es("handle 0 no llega a mpv", -1, m.propiedad(0, "vo", "x"));
        es("handle 0 no se lee", true, m.leer(0, "vo") == null);
        es("observar", 0, m.observar(h, "vid"));
        es("nivel de registro", 0, m.registro(h, "v"));
        es("nivel desconocido", -4, m.registro(h, "zz"));
        es("registro con handle 0", -1, m.registro(0, "v"));
        es("orden", 2, m.orden(h, new String[] {"loadfile", "u"}));
        es("16 argumentos", 16, m.orden(h, "a a a a a a a a a a a a a a a b".split(" ")));
        es("17 se rechazan", -1, m.orden(h, "a a a a a a a a a a a a a a a a b".split(" ")));
        es("registro largo se recorta", 1023, m.esperar(h, 0).length);
        es("propiedad observada", "22|hwdec-current|mediacodec", m.ev(h));
        es("propiedad sin valor", "22|hwdec-current|", m.ev(h));
        es("fin de archivo", "7|4|-13", m.ev(h));
        es("otro evento", "8||", m.ev(h));
        es("sin eventos", "nada", m.ev(h));
        Surface s = new Surface();
        WeakReference<Surface> w = new WeakReference<>(s);
        long ref = m.nuevaReferencia(s);
        s = null;
        System.gc();
        es("la referencia global retiene la Surface", true, w.get() != null);
        m.borrarReferencia(ref);
        m.borrarReferencia(0);
        for (int i = 0; i < 20 && w.get() != null; i++) { System.gc(); Thread.sleep(20); }
        es("al borrarla se libera", true, w.get() == null);
        m.destruir(0);
        m.destruir(h);
        es("destruye una sola vez", "1", new String(m.leer(h, "destruidos")));
        System.exit(mal == 0 ? 0 : 1);
    }
}
