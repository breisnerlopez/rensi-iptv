// Prueba del filtro h264_rensi_campos con la libmpv de Linux (compilar.sh host).
// Uso: prueba_campos <vídeo> [filtro]   (lo lanza prueba_campos.sh)
//
// Decodifica el vídeo por software, con el filtro delante si se da, y escribe una
// línea: fotogramas, cuántos salen marcados como entrelazados, cuántas veces cambia
// la marca de uno al siguiente, una suma de todos los píxeles, otra de los bytes
// que recibe el decodificador, y cuántos paquetes recibe, cuántos sin hora y
// cuántos con la misma hora que el anterior. Con SIN_HORA=1 en el entorno, uno de
// cada dos paquetes llega al filtro sin hora.
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavformat/avformat.h>

static uint64_t suma(uint64_t h, const uint8_t *p, int n)
{
    for (int i = 0; i < n; i++)
        h = (h ^ p[i]) * 1099511628211ULL;
    return h;
}

static int fotogramas, entrelazados, cambios, antes = -1, paquetes, sin_hora;
static int leidos, repetidas;
static int64_t hora = AV_NOPTS_VALUE;
static uint64_t pixeles = 1469598103934665603ULL, bytes = 1469598103934665603ULL;

static void saca(AVCodecContext *dec, AVFrame *f)
{
    while (avcodec_receive_frame(dec, f) >= 0) {
        fotogramas++;
        entrelazados += f->interlaced_frame;
        cambios += antes >= 0 && antes != f->interlaced_frame;
        antes = f->interlaced_frame;
        for (int p = 0; p < 3; p++) {
            int alto = p ? f->height / 2 : f->height;
            int ancho = p ? f->width / 2 : f->width;
            for (int y = 0; y < alto; y++)
                pixeles = suma(pixeles, f->data[p] + y * f->linesize[p], ancho);
        }
        av_frame_unref(f);
    }
}

int main(int argc, char **argv)
{
    AVFormatContext *in = NULL;
    AVBSFContext *bsf = NULL;
    const AVCodec *codec;
    av_log_set_level(AV_LOG_ERROR);
    if (argc < 2 || avformat_open_input(&in, argv[1], NULL, NULL) < 0 ||
        avformat_find_stream_info(in, NULL) < 0)
        return 2;
    int v = av_find_best_stream(in, AVMEDIA_TYPE_VIDEO, -1, -1, &codec, 0);
    if (v < 0)
        return 2;
    AVCodecContext *dec = avcodec_alloc_context3(codec);
    avcodec_parameters_to_context(dec, in->streams[v]->codecpar);
    if (avcodec_open2(dec, codec, NULL) < 0)
        return 2;
    if (argc > 2) {
        // Igual que mpv: si no se puede montar, se sigue sin él.
        if (av_bsf_list_parse_str(argv[2], &bsf) < 0 ||
            avcodec_parameters_copy(bsf->par_in, in->streams[v]->codecpar) < 0 ||
            av_bsf_init(bsf) < 0)
            av_bsf_free(&bsf);
    }
    AVPacket *pkt = av_packet_alloc();
    AVFrame *f = av_frame_alloc();
    while (av_read_frame(in, pkt) >= 0) {
        if (pkt->stream_index == v) {
            // Como llega un canal: el segundo campo de cada fotograma, sin hora.
            if (getenv("SIN_HORA") && leidos++ % 2)
                pkt->pts = AV_NOPTS_VALUE;
            if (bsf) {
                if (av_bsf_send_packet(bsf, pkt) < 0)
                    return 3;
                int r = av_bsf_receive_packet(bsf, pkt);
                if (r == AVERROR(EAGAIN))
                    continue; // se lo queda: saldrá unido al siguiente
                if (r < 0)
                    return 3;
            }
            paquetes++;
            sin_hora += pkt->pts == AV_NOPTS_VALUE;
            repetidas += pkt->pts != AV_NOPTS_VALUE && pkt->pts == hora;
            hora = pkt->pts;
            bytes = suma(bytes, pkt->data, pkt->size);
            if (avcodec_send_packet(dec, pkt) < 0)
                return 4;
            saca(dec, f);
        }
        av_packet_unref(pkt);
    }
    avcodec_send_packet(dec, NULL);
    saca(dec, f);
    printf("fotogramas=%d entrelazados=%d cambios=%d pixeles=%016" PRIx64
           " bytes=%016" PRIx64 " paquetes=%d sin_hora=%d repetidas=%d filtro=%s\n",
           fotogramas, entrelazados, cambios, pixeles, bytes, paquetes, sin_hora,
           repetidas,
           argc > 2 ? (bsf ? "si" : "no_montado") : "ninguno");
    av_bsf_free(&bsf);
    return 0;
}
