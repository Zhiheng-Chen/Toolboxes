using Pkg;Pkg.activate(raw"D:\Toolboxes\JuliaTools");Pkg.instantiate()  # change to the path of the folder PDFTools.jl is in
using PythonCall 
using CondaPkg

function bilateral_filter(input_path::String;output_path::String="",
                         diameter::Int=9,sigma_color::Float64=2500.0,sigma_space::Float64=50.0)
    # diameter: range of pixels of blur; 9 by default
    # sigma_color: range of colors to mix（to what extent to "trust" different colors; larger=more blurred); 100 by default
    # sigma_space: to what extent to "trust" farther away pixels; 75 by defalt

    # import inside function ensures it works even if module is precompiled
    cv2 = pyimport("cv2")

    if !isfile(input_path)
        error("input video not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".mp4"=>"_filtered.mp4")
    end

    # open video capture
    cap = cv2.VideoCapture(input_path)
    
    # get video properties
    fps = pyconvert(Float64,cap.get(cv2.CAP_PROP_FPS))
    width = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    frame_count = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_COUNT))

    # setup video writer
    # Python: cv2.VideoWriter_fourcc(*'mp4v')
    # Julia: pass characters individually
    fourcc = cv2.VideoWriter_fourcc("m","p","4","v")
    out = cv2.VideoWriter(output_path,fourcc,fps,(width,height))

    println("starting bilateral filter on $frame_count frames...")
    
    current_frame = 0
    
    try
        while true
            # read frame
            # cap.read() returns a Python tuple (ret, frame)
            # PythonCall allows 0-based indexing on Python objects
            res = cap.read()
            ret = pyconvert(Bool,res[0]) # convert Python boolean to Julia Bool
            
            if !ret
                break
            end
            
            frame = res[1] # keep this as a Python object rather than a Julia array
            # apply filter
            # we pass the Python object 'frame' directly back to OpenCV
            filtered = cv2.bilateralFilter(frame,diameter,sigma_color,sigma_space)
            
            # write frame
            out.write(filtered)

            current_frame += 1
            if current_frame % 10 == 0
                print("\rprogress: $current_frame / $frame_count")
                GC.gc()
            end
        end
        println("\nfinished; output saved to: $output_path")
        
    catch e
        println("\nerror during processing: $e")
        rethrow(e)
    finally
        # cleanup resources safely
        cap.release()
        out.release()
    end
end

function interp_video(input_path::String;output_path::String="",interpolation::String="2x")
    # optical flow frame interpolation

    cv2 = pyimport("cv2")
    np = pyimport("numpy") # need numpy for meshgrid and array math

    if !isfile(input_path)
        error("input video not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".mp4"=>"_interpolated.mp4")
    end

    # parse multiplier (e.g., "4x"->4)
    multiplier = try
        parse(Int,interpolation[1:end-1])
    catch
        error("invalid interpolation format; use '2x', '4x', etc.")
    end

    cap = cv2.VideoCapture(input_path)
    
    # get properties and convert to Julia types
    fps = pyconvert(Float64,cap.get(cv2.CAP_PROP_FPS))
    width = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    totalFrames = pyconvert(Int,cap.get(cv2.CAP_PROP_FRAME_COUNT))

    # setup VideoWriter
    fourcc = cv2.VideoWriter_fourcc("m","p","4","v")
    fps_out = fps*multiplier
    out = cv2.VideoWriter(output_path,fourcc,fps_out,(width,height))

    println("starting interpolation ($interpolation) on $totalFrames frames...")

    # read first frame
    res = cap.read()
    if !pyconvert(Bool,res[0])
        error("failed to read first frame")
    end
    prev_frame = res[1]
    prev_gray = cv2.cvtColor(prev_frame,cv2.COLOR_BGR2GRAY)

    # pre-calculate the coordinate grid
    # equivalent to: grid_x,grid_y = np.meshgrid(np.arange(w),np.arange(h))
    grid_x,grid_y = np.meshgrid(np.arange(width),np.arange(height))
    
    # equivalent to: np.dstack((grid_x, grid_y)).astype(np.float32)
    # note: must pass a Python List/Tuple to dstack
    base_map = np.dstack((grid_x,grid_y)).astype(np.float32)

    current_frame = 0
    
    try
        while true
            res = cap.read()
            if !pyconvert(Bool,res[0])
                break
            end
            next_frame = res[1]
            next_gray = cv2.cvtColor(next_frame, cv2.COLOR_BGR2GRAY)

            # calculate Optical Flow (Farneback)
            # returns a NumPy array (Py object)
            flow = cv2.calcOpticalFlowFarneback(
                prev_gray,next_gray,nothing,
                pyr_scale=0.5,levels=3,winsize=15,
                iterations=3,poly_n=5,poly_sigma=1.2,flags=0
            )

            # write original frame
            out.write(prev_frame)

            # interpolate intermediate frames
            for i in 1:(multiplier-1)
                alpha = i/multiplier
                
                # math on PyObjects
                # PythonCall forwards these operators to Python's __add__ and __mul__
                # this runs effectively as: flow_map = base_map + (flow * alpha)
                interp_map = base_map+(flow*alpha)
                
                # remap
                mid_frame = cv2.remap(prev_frame,interp_map,nothing,cv2.INTER_LINEAR)
                out.write(mid_frame)
            end

            # update state
            prev_frame = next_frame
            prev_gray = next_gray

            current_frame += 1
            if current_frame % 10 == 0
                print("\rprogress: $current_frame / $totalFrames frames processed")
                GC.gc()
            end
        end

        # write the very last frame
        out.write(prev_frame)
        println("\nfinished; output saved to: $output_path")
    catch e
        println("\nerror: $e")
        rethrow(e)
    finally
        cap.release()
        out.release()
    end
end

function reverse_video(input_path::String;output_path::String="")
    if !isfile(input_path)
        error("input video not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".mp4"=>"_reversed.mp4")
    end

    # locate ffmpeg inside the Conda environment
    # this guarantees we find the tool we just installed
    ffmpeg_exe = CondaPkg.which("ffmpeg")

    # define temporary filenames
    # use the output name as a base to avoid collisions
    temp_video = replace(output_path, r"\.mp4$"i => "_temp_rev_video.mp4")
    temp_audio = replace(output_path, r"\.mp4$"i => "_temp_rev_audio.m4a")

    println("starting reverse process on: $input_path")

    try
        # reverse video (no audio)
        println("reversing video stream...")
        cmd_v = `$ffmpeg_exe -y -v error -i $input_path -an -vf reverse -preset ultrafast $temp_video`
        run(cmd_v)

        # reverse audio if exists
        println("reversing audio stream (if exists)...")
        cmd_a = `$ffmpeg_exe -y -v error -i $input_path -vn -af areverse $temp_audio`
        has_audio = success(cmd_a)

        if has_audio
            println("reversing audio stream...")
            run(`$ffmpeg_exe -y -v error -i $temp_video -i $temp_audio -c:v copy -c:a aac -shortest $output_path`)
        else
            println("no audio stream found. saving video only...")
            mv(temp_video,output_path,force=true)
        end

        println("reverse finished; output: $output_path")
    catch e
        error("FFmpeg failed: $e")
    finally
        # cleanup intermediate files
        # this runs even if an error occurs, keeping your folder clean
        rm(temp_video,force=true)
        rm(temp_audio,force=true)
    end
end