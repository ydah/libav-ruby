# frozen_string_literal: true

module LibAV
  module Native
    module Layout
      V61 = {
        output_format: {flags: 44},
        format_context: {oformat: 16, pb: 32, nb_streams: 44, streams: 48, duration: 104},
        stream: {
          index: 8, codecpar: 16, time_base: 32, start_time: 40, duration: 48,
          nb_frames: 56, avg_frame_rate: 88, r_frame_rate: 216
        },
        codec_context: {
          codec_type: 12, priv_data: 32, bit_rate: 56, flags: 64, time_base: 84,
          framerate: 100, width: 116, height: 120, pix_fmt: 140, gop_size: 332,
          sample_rate: 344, sample_fmt: 348, ch_layout: 352, frame_size: 376
        },
        frame: {
          data: 0, linesize: 64, extended_data: 96, width: 104, height: 108,
          nb_samples: 112, format: 116, pts: 136, sample_rate: 192,
          best_effort_timestamp: 320, ch_layout: 408, duration: 432
        },
        packet: {
          pts: 8, dts: 16, data: 24, size: 32, stream_index: 36,
          duration: 64, time_base: 96
        }
      }.freeze
    end
  end
end
