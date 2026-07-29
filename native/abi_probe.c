#include <stddef.h>
#include <stdio.h>

#include <libavcodec/avcodec.h>
#include <libavcodec/packet.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/frame.h>

#define FIELD(type, field) \
    printf("%s.%s=%zu\n", #type, #field, offsetof(type, field))

int main(void)
{
    printf("pointer_size=%zu\n", sizeof(void *));
    printf("channel_layout_size=%zu\n", sizeof(AVChannelLayout));

    FIELD(AVOutputFormat, flags);

    FIELD(AVFormatContext, oformat);
    FIELD(AVFormatContext, pb);
    FIELD(AVFormatContext, nb_streams);
    FIELD(AVFormatContext, streams);
    FIELD(AVFormatContext, duration);

    FIELD(AVStream, index);
    FIELD(AVStream, time_base);
    FIELD(AVStream, start_time);
    FIELD(AVStream, duration);
    FIELD(AVStream, nb_frames);
    FIELD(AVStream, r_frame_rate);
    FIELD(AVStream, avg_frame_rate);
    FIELD(AVStream, codecpar);

    FIELD(AVCodecContext, codec_type);
    FIELD(AVCodecContext, priv_data);
    FIELD(AVCodecContext, bit_rate);
    FIELD(AVCodecContext, flags);
    FIELD(AVCodecContext, time_base);
    FIELD(AVCodecContext, width);
    FIELD(AVCodecContext, height);
    FIELD(AVCodecContext, gop_size);
    FIELD(AVCodecContext, pix_fmt);
    FIELD(AVCodecContext, sample_rate);
    FIELD(AVCodecContext, sample_fmt);
    FIELD(AVCodecContext, frame_size);
    FIELD(AVCodecContext, framerate);
    FIELD(AVCodecContext, ch_layout);

    FIELD(AVFrame, data);
    FIELD(AVFrame, linesize);
    FIELD(AVFrame, extended_data);
    FIELD(AVFrame, width);
    FIELD(AVFrame, height);
    FIELD(AVFrame, nb_samples);
    FIELD(AVFrame, format);
    FIELD(AVFrame, pts);
    FIELD(AVFrame, best_effort_timestamp);
    FIELD(AVFrame, duration);
    FIELD(AVFrame, sample_rate);
    FIELD(AVFrame, ch_layout);

    FIELD(AVPacket, pts);
    FIELD(AVPacket, dts);
    FIELD(AVPacket, data);
    FIELD(AVPacket, size);
    FIELD(AVPacket, stream_index);
    FIELD(AVPacket, duration);
    FIELD(AVPacket, time_base);

    return 0;
}
