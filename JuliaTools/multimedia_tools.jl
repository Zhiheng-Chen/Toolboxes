# for audio separation functions, need local AI models deployed; check D:\AI\AudioSep\Documentation
using Pkg;Pkg.activate(raw"D:\Toolboxes\JuliaTools")
using PythonCall
using CondaPkg

# ---AI model setup and internal tool functions---
# AI model weight and Python project paths
const PATH_AUDIO_SEP_PROJ   = raw"D:\AI\AudioSep\AudioSeparator"
const PATH_AUDIO_SEP_MODELS = raw"D:\AI\AudioSep\Models"

# model maps
const AUDIO_MODELS = (
    vocal_clean    = "bs_roformer_vocals_revive_v2_unwa.ckpt",
    vocal_balanced = "bs_roformer_vocals_resurrection_unwa.ckpt",
    inst_clean     = "mel_band_roformer_instrumental_fv7z_gabox.ckpt",
    inst_balanced  = "bs_roformer_instrumental_resurrection_unwa.ckpt",
    karaoke        = "mel_band_roformer_karaoke_aufr33_viperx_sdr_10.1956.ckpt",
    dereverb       = "dereverb_mel_band_roformer_anvuew_sdr_19.1729.ckpt",
)

# internal tool：first try the exe in venv (faster); if failed, then do uv run
function _audio_sep_cmd(args::AbstractVector{<:AbstractString})
    venv_exe = joinpath(PATH_AUDIO_SEP_PROJ, ".venv", "Scripts", "audio-separator.exe")
    if isfile(venv_exe)
        return `$venv_exe $args`
    else
        return `uv run --project $PATH_AUDIO_SEP_PROJ --no-sync audio-separator $args`
    end
end

# internal tool: first try ffmpeg and ffprobe in a system path; if failed, then try the ffmpeg and ffprobe in CondaPkg
function _find_ffmpeg()
    exe = Sys.which("ffmpeg")
    return isnothing(exe) ? CondaPkg.which("ffmpeg") : exe
end

function _find_ffprobe()
    exe = Sys.which("ffprobe")
    return isnothing(exe) ? CondaPkg.which("ffprobe") : exe
end

# internal tool: unify time stamp formats
_fmt_time(t::Integer)        = string(t)
_fmt_time(t::Real)           = string(Float64(t))
_fmt_time(t::AbstractString) = String(strip(t))

# internal tool: enables format="copy" to automatically detect audio file extension
function _probe_audio_ext(input_path::AbstractString, track::Integer)
    ffprobe_exe = _find_ffprobe()
    codec = try
        strip(read(`$ffprobe_exe -v error -select_streams a:$track -show_entries stream=codec_name -of default=nw=1:nk=1 $input_path`, String))
    catch
        return "mka"
    end
    codec_map = Dict("aac" => "m4a", "mp3" => "mp3", "opus" => "opus", "flac" => "flac", "vorbis" => "ogg")
    startswith(codec, "pcm_") && return "wav"
    return get(codec_map, codec, "mka")
end

const _AUDIO_EXTS = Set([".wav", ".mp3", ".flac", ".m4a", ".aac", ".ogg", ".opus", ".mka"])

# ---audio separation functions (based on uv + RTX 5070 CUDA 13)---
"""
    list_audio_models(filter="")

check models in audio-separator, such as `list_audio_models("reverb")` or `list_audio_models("vocals")`
"""
function list_audio_models(filter::AbstractString="")
    args = String["--list_models"]
    if !isempty(filter)
        push!(args, "--list_filter", String(filter))
    end
    run(_audio_sep_cmd(args))
end

"""
    separate_audio(input_path; model=nothing, ensemble_preset=nothing, single_stem=nothing, output_dir=nothing, output_format="WAV", autocast=true)

low-level function; supports audio and video files (e.g., .wav / .mp3 / .flac / .mp4)
"""
function separate_audio(
    input_path::AbstractString;
    model::Union{AbstractString, Nothing}=nothing,
    ensemble_preset::Union{AbstractString, Nothing}=nothing,
    single_stem::Union{AbstractString, Nothing}=nothing,
    output_dir::Union{AbstractString, Nothing}=nothing,
    output_format::AbstractString="WAV",
    autocast::Bool=true,
)
    isfile(input_path) || error("input file not found: $input_path")
    in_abs  = abspath(input_path)
    out_dir = isnothing(output_dir) ? dirname(in_abs) : abspath(output_dir)
    mkpath(out_dir)

    args = String[
        in_abs,
        "--model_file_dir", PATH_AUDIO_SEP_MODELS,
        "--output_dir", out_dir,
        "--output_format", uppercase(String(output_format)),
    ]

    if !isnothing(ensemble_preset)
        push!(args, "--ensemble_preset", String(ensemble_preset))
    elseif !isnothing(model)
        push!(args, "--model_filename", String(model))
    end

    if !isnothing(single_stem)
        push!(args, "--single_stem", String(single_stem))
    end
    autocast && push!(args, "--use_autocast")

    run(_audio_sep_cmd(args))
    return out_dir
end

"""
    extract_vocals(input_path; clean=true, ensemble=false, dereverb=false, dereverb_model="dereverb_mel_band_roformer_anvuew_sdr_19.1729.ckpt", output_dir=nothing, output_format="WAV")

defaults to extra-clean
- `clean=true`: prioritizes suppression of instruments; `false`: balanced
- `ensemble=true`: dual-model; good quality but slow
- `dereverb=true`: de-reverbs; creates and deletes an intermediate file

for de-reverbing, can choose different levels of strength:
- `dereverb_mel_band_roformer_less_aggressive_anvuew_sdr_18.8050.ckpt` is less aggressive
- `dereverb_mel_band_roformer_anvuew_sdr_19.1729.ckpt` is moderate
- `dereverb_mel_band_roformer_mono_anvuew.ckpt` is more aggressive
"""
function extract_vocals(
    input_path::AbstractString;
    clean::Bool=true,
    ensemble::Bool=false,
    dereverb::Bool=false,
    dereverb_model::AbstractString=AUDIO_MODELS.dereverb,
    output_dir::Union{AbstractString, Nothing}=nothing,
    output_format::AbstractString="WAV",
)
    in_abs  = abspath(input_path)
    out_dir = isnothing(output_dir) ? dirname(in_abs) : abspath(output_dir)

    model  = ensemble ? nothing : (clean ? AUDIO_MODELS.vocal_clean : AUDIO_MODELS.vocal_balanced)
    preset = ensemble ? (clean ? "vocal_clean" : "vocal_balanced") : nothing

    if !dereverb
        return separate_audio(
            in_abs;
            model=model, ensemble_preset=preset,
            single_stem="Vocals", output_dir=out_dir, output_format=output_format,
        )
    end

    # extract vocals -> dereverb
    mktempdir() do tmpdir
        println("[1/2] extracting vocals...")
        separate_audio(
            in_abs;
            model=model, ensemble_preset=preset,
            single_stem="Vocals", output_dir=tmpdir, output_format="WAV",
        )
        vocal_files = readdir(tmpdir; join=true)
        isempty(vocal_files) && error("vocal extraction failed; please check the above log")

        println("[2/2] de-reverbing...")
        separate_audio(
            first(vocal_files);
            model=dereverb_model,
            single_stem="noreverb",
            output_dir=out_dir,
            output_format=output_format,
        )
    end
    return out_dir
end

"""
    remove_vocals(input_path; clean=true, ensemble=false, keep_backing=false, output_dir=nothing, output_format="WAV")

removes vocals (leaving instruments)
- `clean=true`: prioritizes cleanness; `false`: faster and better high-frequency instrument quality
- `ensemble=true`: dual-model; good quality but slow
- `keep_backing=true`: karaoke style (keeps background harmony)
"""
function remove_vocals(
    input_path::AbstractString;
    clean::Bool=true,
    ensemble::Bool=false,
    keep_backing::Bool=false,
    output_dir::Union{AbstractString, Nothing}=nothing,
    output_format::AbstractString="WAV",
)
    if keep_backing
        return separate_audio(
            input_path;
            model = ensemble ? nothing : AUDIO_MODELS.karaoke,
            ensemble_preset = ensemble ? "karaoke" : nothing,
            single_stem="Instrumental",
            output_dir=output_dir,
            output_format=output_format,
        )
    end

    model  = ensemble ? nothing : (clean ? AUDIO_MODELS.inst_clean : AUDIO_MODELS.inst_balanced)
    preset = ensemble ? (clean ? "instrumental_clean" : "instrumental_balanced") : nothing
    return separate_audio(
        input_path;
        model=model, ensemble_preset=preset,
        single_stem="Instrumental",
        output_dir=output_dir,
        output_format=output_format,
    )
end

# ---video processing functions---
"""
    trim_media(input_path; start_time=nothing, end_time=nothing, accurate=false, output_path=nothing)

trim video/audio file from `start_time` to `end_time`
- supports `Int`/'Float` (seconds) or `"MM:SS"` / `"HH:MM:SS.ms"` strings
- `accurate=true`: slow, heavy encoding
- `accurate=false`: lossless copy; rounds to the nearest frame
"""
function trim_media(
    input_path::AbstractString;
    start_time::Union{Real, AbstractString, Nothing}=nothing,
    end_time::Union{Real, AbstractString, Nothing}=nothing,
    accurate::Bool=false,
    output_path::Union{AbstractString, Nothing}=nothing
)
    isfile(input_path) || error("input file not found: $input_path")
    isnothing(start_time) && isnothing(end_time) && error("need at least one value for start_time and end_time")

    in_abs = abspath(input_path)
    base, in_ext = splitext(in_abs)

    if isnothing(output_path)
        s_tag = isnothing(start_time) ? "0" : replace(_fmt_time(start_time), ":" => "-")
        e_tag = isnothing(end_time)   ? "end" : replace(_fmt_time(end_time), ":" => "-")
        out_abs = "$(base)_$(s_tag)_to_$(e_tag)$(in_ext)"
    else
        out_abs = abspath(output_path)
        mkpath(dirname(out_abs))
    end

    _, out_ext = splitext(out_abs)
    need_reencode = accurate || (lowercase(in_ext) != lowercase(out_ext))

    args = String["-y", "-v", "error"]
    !isnothing(start_time) && append!(args, ["-ss", _fmt_time(start_time)])
    !isnothing(end_time)   && append!(args, ["-to", _fmt_time(end_time)])
    append!(args, ["-i", in_abs])

    if !need_reencode
        append!(args, ["-c", "copy", "-avoid_negative_ts", "make_zero"])
    elseif lowercase(out_ext) in _AUDIO_EXTS
        push!(args, "-vn")  # audio only
    else
        append!(args, ["-c:v", "libx264", "-crf", "18", "-preset", "fast", "-c:a", "aac", "-b:a", "192k"])
    end

    push!(args, out_abs)
    ffmpeg_exe = _find_ffmpeg()
    run(`$ffmpeg_exe $args`)
    println("media trimmed: $out_abs")
    return out_abs
end

"""
    extract_audio(input_path; format="wav", track=0, export_muted_video=false, output_path=nothing)

separates audio from video
- `track=0`: audio track index
"""
function extract_audio(
    input_path::AbstractString;
    format::AbstractString="wav",
    track::Integer=0,
    export_muted_video::Bool=false,
    output_path::Union{AbstractString, Nothing}=nothing
)
    isfile(input_path) || error("input file not found: $input_path")
    in_abs = abspath(input_path)
    base, in_ext = splitext(in_abs)
    fmt = lowercase(String(format))

    ext = fmt == "copy" ? _probe_audio_ext(in_abs, track) : fmt
    audio_out = isnothing(output_path) ? "$(base)_audio.$(ext)" : abspath(output_path)
    mkpath(dirname(audio_out))

    codec_args = if fmt == "wav"
        ["-c:a", "pcm_s16le"]
    elseif fmt == "flac"
        ["-c:a", "flac"]
    elseif fmt == "mp3"
        ["-c:a", "libmp3lame", "-q:a", "2"]
    elseif fmt == "m4a"
        ["-c:a", "aac", "-b:a", "256k"]
    elseif fmt == "copy"
        ["-c:a", "copy"]
    else
        error("unsupported audio format: $format (supported formats are wav / flac / mp3 / m4a / copy)")
    end

    ffmpeg_exe = _find_ffmpeg()
    run(`$ffmpeg_exe -y -v error -i $in_abs -vn -map 0:a:$track $codec_args $audio_out`)
    println("audio extracted: $audio_out")

    if export_muted_video
        video_out = "$(base)_muted$(in_ext)"
        run(`$ffmpeg_exe -y -v error -i $in_abs -an -c:v copy $video_out`)
        println("muted video exported: $video_out")
        return (audio_out, video_out)
    end
    return audio_out
end

"""
    bilateral_filter(input_path; diameter=9, sigma_color=2500.0, sigma_space=50.0, output_path=nothing)

- diameter: range of pixels of blur
- sigma_color: range of colors to mix (to what extent to "trust" different colors; larger=more blurred)
- sigma_space: to what extent to "trust" farther away pixels
"""
function bilateral_filter(
    input_path::AbstractString;
    diameter::Integer=9,
    sigma_color::Real=2500.0,
    sigma_space::Real=50.0,
    output_path::Union{AbstractString, Nothing}=nothing
)
    isfile(input_path) || error("input video not found: $input_path")
    if isnothing(output_path)
        base, _ = splitext(input_path)
        output_path = "$(base)_filtered.mp4"
    end

    cv2 = pyimport("cv2")
    cap = cv2.VideoCapture(String(input_path))
    fps = pyconvert(Float64, cap.get(cv2.CAP_PROP_FPS))
    width = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    frame_count = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_COUNT))

    fourcc = cv2.VideoWriter_fourcc("m", "p", "4", "v")
    out = cv2.VideoWriter(String(output_path), fourcc, fps, (width, height))

    d_int = Int(diameter)
    sc_f64 = Float64(sigma_color)
    ss_f64 = Float64(sigma_space)

    println("starting bilateral filter on $frame_count frames...")
    current_frame = 0
    try
        while true
            res = cap.read()
            pyconvert(Bool, res[0]) || break
            filtered = cv2.bilateralFilter(res[1], d_int, sc_f64, ss_f64)
            out.write(filtered)

            current_frame += 1
            if current_frame % 10 == 0
                print("\rprogress: $current_frame / $frame_count")
                GC.gc()
            end
        end
        println("\nfinished; output saved to: $output_path")
    finally
        cap.release()
        out.release()
    end
    return output_path
end

"""
    interp_video(input_path; multiplier=2, output_path=nothing)

video frame interpolation based on the optical flow method
"""
function interp_video(
    input_path::AbstractString;
    multiplier::Integer=2,
    output_path::Union{AbstractString, Nothing}=nothing
)
    isfile(input_path) || error("input video not found: $input_path")
    multiplier >= 2 || error("multiplier must be >= 2")
    if isnothing(output_path)
        base, _ = splitext(input_path)
        output_path = "$(base)_$(multiplier)x.mp4"
    end

    cv2 = pyimport("cv2")
    np  = pyimport("numpy")

    cap = cv2.VideoCapture(String(input_path))
    fps = pyconvert(Float64, cap.get(cv2.CAP_PROP_FPS))
    width = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    total_frames = pyconvert(Int, cap.get(cv2.CAP_PROP_FRAME_COUNT))

    fourcc = cv2.VideoWriter_fourcc("m", "p", "4", "v")
    out = cv2.VideoWriter(String(output_path), fourcc, fps * multiplier, (width, height))

    println("starting $(multiplier)x interpolation on $total_frames frames...")
    res = cap.read()
    pyconvert(Bool, res[0]) || error("failed to read first frame")
    prev_frame = res[1]
    prev_gray  = cv2.cvtColor(prev_frame, cv2.COLOR_BGR2GRAY)

    grid_x, grid_y = np.meshgrid(np.arange(width), np.arange(height))
    base_map = np.dstack((grid_x, grid_y)).astype(np.float32)

    current_frame = 0
    try
        while true
            res = cap.read()
            pyconvert(Bool, res[0]) || break
            next_frame = res[1]
            next_gray  = cv2.cvtColor(next_frame, cv2.COLOR_BGR2GRAY)

            flow = cv2.calcOpticalFlowFarneback(
                prev_gray, next_gray, nothing,
                pyr_scale=0.5, levels=3, winsize=15,
                iterations=3, poly_n=5, poly_sigma=1.2, flags=0,
            )

            out.write(prev_frame)
            for i in 1:(multiplier - 1)
                alpha = i / multiplier
                interp_map = base_map + (flow * alpha)
                mid_frame = cv2.remap(prev_frame, interp_map, nothing, cv2.INTER_LINEAR)
                out.write(mid_frame)
            end

            prev_frame = next_frame
            prev_gray  = next_gray
            current_frame += 1
            if current_frame % 10 == 0
                print("\rprogress: $current_frame / $total_frames")
                GC.gc()
            end
        end
        out.write(prev_frame)
        println("\nfinished; output saved to: $output_path")
    finally
        cap.release()
        out.release()
    end
    return output_path
end

"""
    reverse_video(input_path; output_path=nothing)
"""
function reverse_video(
    input_path::AbstractString;
    output_path::Union{AbstractString, Nothing}=nothing,
)
    isfile(input_path) || error("input video not found: $input_path")
    if isnothing(output_path)
        base, _ = splitext(input_path)
        output_path = "$(base)_reversed.mp4"
    end

    ffmpeg_exe = _find_ffmpeg()
    base_out, _ = splitext(output_path)
    temp_video = "$(base_out)_temp_rev_video.mp4"
    temp_audio = "$(base_out)_temp_rev_audio.m4a"

    println("starting reverse process on: $input_path")
    try
        run(`$ffmpeg_exe -y -v error -i $input_path -an -vf reverse -preset ultrafast $temp_video`)
        has_audio = success(`$ffmpeg_exe -y -v error -i $input_path -vn -af areverse $temp_audio`)

        if has_audio
            run(`$ffmpeg_exe -y -v error -i $temp_video -i $temp_audio -c:v copy -c:a aac -shortest $output_path`)
        else
            mv(temp_video, output_path; force=true)
        end
        println("reverse finished; output: $output_path")
    finally
        rm(temp_video; force=true)
        rm(temp_audio; force=true)
    end
    return output_path
end