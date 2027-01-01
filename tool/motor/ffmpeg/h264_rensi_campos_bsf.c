/*
 * Rensi: marca de entrelazado uniforme en H.264.
 *
 * Un canal 1080i trae a ratos fotogramas anunciados como progresivos (SEI de
 * temporización: pic_struct = 0 o ct_type = 0). Hay televisores cuyo decodificador
 * pasa esa marca fotograma a fotograma y cuya cadena de imagen se reinicia con cada
 * cambio. Este filtro cuenta esos cambios y, si se le pide, deja la marca igual en
 * todos los fotogramas antes de que lleguen al decodificador.
 *
 * modo=0 (mira): no toca nada. modo=1 (marca): los fotogramas anunciados como
 * progresivos se anuncian como dos campos, pero solo si el flujo admite campos
 * (frame_mbs_only_flag = 0) y, además, o el fotograma está codificado en campos o
 * hasta ahora van más entrelazados que progresivos: un canal progresivo de verdad
 * no se toca. modo=2 (quita): en un flujo que admite campos, quita el SEI de
 * temporización. Nunca falla: lo que no entiende pasa como llegó.
 *
 * Además, en un flujo de campos sueltos (PAFF) FFmpeg da cada campo en su paquete y
 * el segundo sin hora, que MediaCodec recibe con hora 0. modo=3 (junta): los dos
 * campos de un fotograma salen en un solo paquete, con la hora del primero; un
 * campo sin pareja se tira. modo=4 (pts): sin juntar, el campo sin hora lleva la
 * del anterior más lo que dura un campo.
 *
 * This file is part of FFmpeg.
 *
 * FFmpeg is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with FFmpeg; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
 */

#include "libavutil/avstring.h"
#include "libavutil/opt.h"

#include "bsf.h"
#include "bsf_internal.h"
#include "cbs.h"
#include "cbs_h264.h"
#include "cbs_sei.h"
#include "h264.h"
#include "sei.h"

enum { MODO_MIRA, MODO_MARCA, MODO_QUITA, MODO_JUNTA, MODO_PTS };

typedef struct CamposContext {
    const AVClass *class;
    CodedBitstreamContext *cbc;
    CodedBitstreamFragment au;
    int modo;

    int orden;          // pic_struct de los fotogramas entrelazados: 3 o 4
    int antes_sei;      // marca del fotograma anterior según el SEI (-1: ninguna)
    int antes_cod;      // y según cómo está codificado
    int avisado;        // imagen del último aviso
    int64_t imagenes, ent_sei, ent_cod, prog_sei, prog_cod;
    int64_t cambios_sei, cambios_cod, tocados, errores;
    // Cómo viene cada imagen: un campo suelto, un cuadro con macrobloques de campo
    // (MBAFF) o un cuadro entero. Hay decodificadores que marcan como progresivo
    // todo lo que no sea un campo. [sin_sei]: imágenes sin SEI de temporización en
    // un flujo que dice llevarlo.
    int antes_est;
    int64_t campos, mbaff, cuadros, cambios_est, sin_sei;
    // Paquetes que entran y salen, los que entran sin hora, fotogramas juntados,
    // campos sin pareja tirados y horas puestas.
    int64_t entran, salen, sin_pts, unidos, sueltos, pts_puestos;
    AVPacket *medio;    // primer campo, a la espera del segundo
    int medio_num, medio_abajo;
    int64_t ultimo_pts, campo_dur;
    // Lo último contado, para quien monta el filtro (opciones de solo lectura).
    char *informe;
    int64_t informes;
} CamposContext;

static const CodedBitstreamUnitType campos_tipos[] = {
    H264_NAL_SPS, H264_NAL_PPS, H264_NAL_SEI, H264_NAL_SLICE, H264_NAL_IDR_SLICE,
};

static void campos_aviso(AVBSFContext *bsf, const char *por)
{
    CamposContext *c = bsf->priv_data;
    // Un canal cuenta como entrelazado si algo lo anuncia así alguna vez.
    av_freep(&c->informe);
    c->informe = av_asprintf(
           "campos %s ent=%d img=%"PRId64" prog_sei=%"PRId64" prog_cod=%"PRId64
           " cambios_sei=%"PRId64" cambios_cod=%"PRId64" tocados=%"PRId64
           " errores=%"PRId64" modo=%d campos=%"PRId64" mbaff=%"PRId64
           " cuadros=%"PRId64" cambios_est=%"PRId64" sin_sei=%"PRId64
           " entran=%"PRId64" salen=%"PRId64" sin_pts=%"PRId64" unidos=%"PRId64
           " sueltos=%"PRId64" pts_puestos=%"PRId64,
           por, c->ent_sei + c->ent_cod > 0, c->imagenes, c->prog_sei,
           c->prog_cod, c->cambios_sei, c->cambios_cod, c->tocados, c->errores,
           c->modo, c->campos, c->mbaff, c->cuadros, c->cambios_est, c->sin_sei,
           c->entran, c->salen, c->sin_pts, c->unidos, c->sueltos, c->pts_puestos);
    c->informes++;
    if (c->informe)
        av_log(bsf, AV_LOG_VERBOSE, "%s\n", c->informe);
    c->avisado = c->imagenes;
}

static int campos_filter(AVBSFContext *bsf, AVPacket *pkt)
{
    CamposContext *c = bsf->priv_data;
    CodedBitstreamFragment *au = &c->au;
    const H264RawSPS *sps = NULL;
    int err, i, j;
    int cod = -1, sei = -1, est = -1, hay_sei = 0, hay_imagen = 0, tocar = 0;
    int cambia = 0, num = -1, abajo = 0;

    err = ff_bsf_get_packet_ref(bsf, pkt);
    if (err == AVERROR_EOF && c->imagenes > c->avisado)
        campos_aviso(bsf, "fin");
    if (err < 0)
        return err;
    c->entran++;
    if (pkt->pts == AV_NOPTS_VALUE)
        c->sin_pts++;

    err = ff_cbs_read_packet(c->cbc, au, pkt);
    if (err < 0) {
        c->errores++;
        goto fin;
    }

    for (i = 0; i < au->nb_units; i++) {
        CodedBitstreamUnit *u = &au->units[i];
        if ((u->type == H264_NAL_SLICE || u->type == H264_NAL_IDR_SLICE) &&
            u->content && !hay_imagen) {
            const H264RawSliceHeader *sh = &((H264RawSlice *)u->content)->header;
            const CodedBitstreamH264Context *h = c->cbc->priv_data;
            sps = h->active_sps;
            hay_imagen = 1;
            if (sps)
                cod = !sps->frame_mbs_only_flag &&
                      (sh->field_pic_flag || sps->mb_adaptive_frame_field_flag);
            num = sh->frame_num;
            abajo = sh->bottom_field_flag;
            if (sps && sps->vui_parameters_present_flag &&
                sps->vui.timing_info_present_flag && sps->vui.time_scale &&
                bsf->time_base_in.num > 0)
                c->campo_dur = av_rescale_q(sps->vui.num_units_in_tick,
                                            (AVRational){ 1, sps->vui.time_scale },
                                            bsf->time_base_in);
            // 0: campo; 1: cuadro MBAFF; 2: cuadro entero.
            if (sps)
                est = sh->field_pic_flag ? 0 :
                      !sps->frame_mbs_only_flag &&
                      sps->mb_adaptive_frame_field_flag ? 1 : 2;
        }
    }
    if (!hay_imagen)
        goto fin;

    for (i = 0; i < au->nb_units; i++) {
        CodedBitstreamUnit *u = &au->units[i];
        H264RawSEI *raw = u->content;
        int con_tiempo = 0;
        if (u->type != H264_NAL_SEI || !raw)
            continue;
        for (j = 0; j < raw->message_list.nb_messages; j++) {
            SEIRawMessage *m = &raw->message_list.messages[j];
            H264RawSEIPicTiming *t = m->payload;
            int prog, k, n;
            if (m->payload_type != SEI_TYPE_PIC_TIMING || !t)
                continue;
            con_tiempo = hay_sei = 1;
            if (!sps || !sps->vui_parameters_present_flag ||
                !sps->vui.pic_struct_present_flag)
                continue;
            if (t->pic_struct == 3 || t->pic_struct == 4)
                c->orden = t->pic_struct;
            else if (t->pic_struct == 1 || t->pic_struct == 2)
                c->orden = c->orden ? c->orden : t->pic_struct + 2;
            if (t->pic_struct > 6)
                continue; // fotograma repetido: ni una cosa ni otra
            // Como FFmpeg: manda pic_struct, y ct_type si viene lo corrige.
            prog = t->pic_struct == 0;
            n = t->pic_struct == 0 ? 1 : t->pic_struct <= 2 ? 1 :
                t->pic_struct <= 4 ? 2 : 3;
            for (k = 0; k < n; k++) {
                if (t->clock_timestamp_flag[k] && t->timestamp[k].ct_type < 2 &&
                    t->pic_struct <= 4)
                    prog = t->timestamp[k].ct_type == 0;
            }
            sei = !prog;
            if (!prog || c->modo != MODO_MARCA || sps->frame_mbs_only_flag ||
                !(cod == 1 || c->ent_sei > c->prog_sei))
                continue;
            // Progresivo dentro de un flujo entrelazado: dos campos, en el orden
            // que lleva el canal.
            if (t->pic_struct == 0) {
                t->pic_struct = c->orden >= 3 ? c->orden : 3;
                t->clock_timestamp_flag[1] = 0;
            }
            for (k = 0; k < n; k++) {
                if (t->clock_timestamp_flag[k] && t->timestamp[k].ct_type == 0)
                    t->timestamp[k].ct_type = 1;
            }
            tocar = 1;
        }
        if (con_tiempo && c->modo == MODO_QUITA && sps &&
            !sps->frame_mbs_only_flag)
            tocar = 1;
        // Solo se reescribe lo que cambia: el resto sale con sus bytes de origen.
        // (Al quitar, ff_cbs_sei_delete_message_type mira todos los SEI.)
        if (c->modo == MODO_MIRA || (c->modo == MODO_MARCA && !con_tiempo)) {
            av_buffer_unref(&u->content_ref);
            u->content = NULL;
        }
    }

    c->imagenes++;
    if (cod >= 0) {
        cod ? c->ent_cod++ : c->prog_cod++;
        if (c->antes_cod >= 0 && c->antes_cod != cod)
            c->cambios_cod++, cambia = 1;
        c->antes_cod = cod;
    }
    if (est >= 0) {
        est == 0 ? c->campos++ : est == 1 ? c->mbaff++ : c->cuadros++;
        if (c->antes_est >= 0 && c->antes_est != est)
            c->cambios_est++, cambia = 1;
        c->antes_est = est;
    }
    if (!hay_sei && sps && sps->vui_parameters_present_flag &&
        sps->vui.pic_struct_present_flag) {
        c->sin_sei++;
        cambia = 1;
    }
    if (sei >= 0) {
        if (c->antes_sei >= 0 && c->antes_sei != sei)
            c->cambios_sei++, cambia = 1;
        sei ? c->ent_sei++ : c->prog_sei++;
        c->antes_sei = sei;
    }
    // Cada cambio, con su hora; si no paran, cuatro por segundo.
    if (cambia && c->imagenes - c->avisado >= 8)
        campos_aviso(bsf, "cambio");
    if (c->imagenes == 60 || c->imagenes - c->avisado >= 1800)
        campos_aviso(bsf, c->imagenes == 60 ? "inicio" : "resumen");

    if (!tocar)
        goto fin;
    for (i = 0; i < au->nb_units; i++) {
        CodedBitstreamUnit *u = &au->units[i];
        if (u->type != H264_NAL_SEI) {
            av_buffer_unref(&u->content_ref);
            u->content = NULL;
        }
    }
    if (c->modo == MODO_QUITA)
        ff_cbs_sei_delete_message_type(c->cbc, au, SEI_TYPE_PIC_TIMING);
    err = ff_cbs_write_packet(c->cbc, pkt, au);
    if (err < 0)
        c->errores++;
    else
        c->tocados++;

fin:
    ff_cbs_fragment_reset(au);

    if (c->modo == MODO_PTS) {
        if (pkt->pts != AV_NOPTS_VALUE) {
            c->ultimo_pts = pkt->pts;
        } else if (est == 0 && c->ultimo_pts != AV_NOPTS_VALUE) {
            // Nunca 0 ni la misma que otro paquete.
            pkt->pts = c->ultimo_pts += FFMAX(c->campo_dur, 1);
            c->pts_puestos++;
        }
    }
    if (c->modo == MODO_JUNTA && c->medio && hay_imagen) {
        int pareja = est == 0 && c->medio->data && c->medio_num == num &&
                     c->medio_abajo != abajo;
        if (pareja && av_grow_packet(c->medio, pkt->size) >= 0) {
            memcpy(c->medio->data + c->medio->size - pkt->size, pkt->data,
                   pkt->size);
            c->medio->duration += pkt->duration;
            av_packet_unref(pkt);
            av_packet_move_ref(pkt, c->medio);
            c->unidos++;
        } else {
            // Un campo que se quedó sin pareja (corte, empalme) no se decodifica.
            if (c->medio->data)
                c->sueltos++;
            av_packet_unref(c->medio);
            if (est == 0) {
                av_packet_move_ref(c->medio, pkt);
                c->medio_num   = num;
                c->medio_abajo = abajo;
                return AVERROR(EAGAIN);
            }
        }
    }
    c->salen++;
    return 0;
}

static void campos_flush(AVBSFContext *bsf)
{
    CamposContext *c = bsf->priv_data;
    c->antes_sei = c->antes_cod = c->antes_est = -1;
    c->ultimo_pts = AV_NOPTS_VALUE;
    if (c->medio)
        av_packet_unref(c->medio);
}

static int campos_init(AVBSFContext *bsf)
{
    CamposContext *c = bsf->priv_data;
    int err;

    c->antes_sei = c->antes_cod = c->antes_est = -1;
    c->ultimo_pts = AV_NOPTS_VALUE;
    c->medio = av_packet_alloc();
    err = ff_cbs_init(&c->cbc, AV_CODEC_ID_H264, bsf);
    if (err < 0)
        return err;
    c->cbc->decompose_unit_types    = campos_tipos;
    c->cbc->nb_decompose_unit_types = FF_ARRAY_ELEMS(campos_tipos);

    if (bsf->par_in->extradata) {
        // Solo para aprender SPS y PPS; si no se entiende, vendrán en el flujo.
        ff_cbs_read_extradata(c->cbc, &c->au, bsf->par_in);
        ff_cbs_fragment_reset(&c->au);
    }
    return 0;
}

static void campos_close(AVBSFContext *bsf)
{
    CamposContext *c = bsf->priv_data;
    av_packet_free(&c->medio);
    ff_cbs_fragment_free(&c->au);
    ff_cbs_close(&c->cbc);
}

#define OFFSET(x) offsetof(CamposContext, x)
#define FLAGS (AV_OPT_FLAG_VIDEO_PARAM | AV_OPT_FLAG_BSF_PARAM)
static const AVOption campos_options[] = {
    { "modo", "0: solo mira; 1: marca uniforme; 2: quita el SEI de temporización; "
              "3: junta los dos campos; 4: pone hora al campo que no la trae",
      OFFSET(modo), AV_OPT_TYPE_INT, { .i64 = MODO_MIRA }, 0, 4, FLAGS },
    { "informe", "lo último contado", OFFSET(informe), AV_OPT_TYPE_STRING,
      { .str = NULL }, 0, 0, FLAGS | AV_OPT_FLAG_EXPORT | AV_OPT_FLAG_READONLY },
    { "informes", "cuántos informes lleva", OFFSET(informes), AV_OPT_TYPE_INT64,
      { .i64 = 0 }, 0, INT64_MAX, FLAGS | AV_OPT_FLAG_EXPORT | AV_OPT_FLAG_READONLY },
    { NULL }
};

static const AVClass campos_class = {
    .class_name = "h264_rensi_campos",
    .item_name  = av_default_item_name,
    .option     = campos_options,
    .version    = LIBAVUTIL_VERSION_INT,
};

static const enum AVCodecID campos_codec_ids[] = {
    AV_CODEC_ID_H264, AV_CODEC_ID_NONE,
};

const FFBitStreamFilter ff_h264_rensi_campos_bsf = {
    .p.name         = "h264_rensi_campos",
    .p.codec_ids    = campos_codec_ids,
    .p.priv_class   = &campos_class,
    .priv_data_size = sizeof(CamposContext),
    .init           = campos_init,
    .close          = campos_close,
    .flush          = campos_flush,
    .filter         = campos_filter,
};
