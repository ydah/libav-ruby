# frozen_string_literal: true

module LibAV
  module Native
    module Layout
      V60 = {
        output_format: {flags: 44},
        format_context: {oformat: 16, pb: 32, nb_streams: 44, streams: 48, duration: 72},
        stream: {
          index: 8, codecpar: 16, time_base: 32, start_time: 40, duration: 48,
          nb_frames: 56, avg_frame_rate: 88, r_frame_rate: 216
        },
        codec_context: {
          codec_type: 12, priv_data: 32, bit_rate: 56, flags: 76, time_base: 100,
          width: 116, height: 120, gop_size: 132, pix_fmt: 136, sample_rate: 352,
          sample_fmt: 360, frame_size: 364, framerate: 704, ch_layout: 912
        },
        frame: {
          data: 0, linesize: 64, extended_data: 96, width: 104, height: 108,
          nb_samples: 112, format: 116, pts: 136, sample_rate: 208,
          best_effort_timestamp: 344, ch_layout: 448, duration: 472
        },
        packet: {
          pts: 8, dts: 16, data: 24, size: 32, stream_index: 36,
          duration: 64, time_base: 96
        }
      }.freeze
    end
  end
end
