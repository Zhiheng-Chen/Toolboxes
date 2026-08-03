# need MuPDF, Ghostscript, and Draw.io installed
# make sure the path names of PDFs have ".pdf" at the end

using Pkg;Pkg.activate(raw"D:\Toolboxes\JuliaTools");Pkg.instantiate()  # change to the path of the folder PDFTools.jl is in

const path_mu = raw"D:\Program Files\mupdf-1.28.0-windows\mutool.exe"  # change to local MuPDF mutool path
const path_gs = raw"D:\Program Files\gs\gs10.06.0\bin\gswin64c.exe" # change to the local Ghostscript installation path
const path_tessdata = raw"D:\Program Files\gs\gs10.06.0\Resource\tessdata"  # change to Tess data path for Ghostscript OCR
const path_drawio = raw"D:\Program Files\draw.io\draw.io.exe"   # change to the local Draw.io installation path

# repair and compress PDF
function repair_pdf(input_path::String;output_path::String="",method::String="MuPDF")
    if !isfile(input_path)
        error("file not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".pdf"=>"_fixed.pdf")
    end

    if method == "MuPDF"
        cmd = `"$path_mu" clean -g "$input_path" "$output_path"`
    elseif method == "Ghostscript"
        # Ghostscript arguments
        flags = [
            "-dSAFER",
            "-sDEVICE=pdfwrite",
            "-dCompatibilityLevel=1.4",
            "-dPDFSETTINGS=/prepress",
            "-dEmbedAllFonts=true",
            "-dSubsetFonts=true",
            "-dDetectDuplicateImages=true",
            "-dCompressFonts=true",
            "-dAutoRotatePages=/None",
            # "-dHaveTransparency=false", # commented out to prevent black pages
            "-o",output_path,
            "-f",input_path
        ]
        cmd = `$path_gs $flags`
    else
        error("method does not exist: $method")
    end

    # execute command
    println("processing: $input_path")
    run(cmd)
    println("repair complete; saved to: $output_path")
end

# merge PDFs
function merge_pdfs(input_files::Vector{String};output_path::String="")
    if isempty(input_files)
        error("input vector is empty; provide at least one PDF")
    end
    if isempty(output_path)
        output_path = replace(input_files[1],".pdf"=>"_merged.pdf")
    end

    # MuPDF syntax: mutool merge -o output.pdf input1.pdf input2.pdf
    cmd = vcat(["merge","-o",output_path],input_files)
    println("merging $(length(input_files)) files")
    run(`"$path_mu" $cmd`)
    println("merge complete; saved to: $output_path")
end

# extract pages
function extract_pages(input_path::String,page_list::Vector{Int64};output_path::String="")
    if !isfile(input_path)
        error("file not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".pdf"=>"_extracted.pdf")
    end

    # convert Vector to String
    page_list_string = join(page_list,",")

    # MuPDF syntax for extraction: mutool clean input.pdf output.pdf [pages]
    cmd = `"$path_mu" clean "$input_path" "$output_path" $page_list_string`
    println("extracting pages $page_list_string")
    run(cmd)
    println("extraction complete; saved to: $output_path")
end

# OCR 
function ocr(input_path::String;output_path::String="",language::String="eng",dpi=300)
    if !isfile(input_path)
        error("file not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,".pdf"=>"_ocr.pdf")
    end

    # Ghostscript arguments for OCR
    flags = [
        "-dSAFER",
        "-sDEVICE=pdfocr8",       # Ghostscript's OCR output device
        "-r$(dpi)",                  # 300 DPI is the sweet spot for OCR accuracy
        "-sOCRLanguage=$language", # default is English ("eng")
        "-dAutoRotatePages=/None",
        "-o",output_path,
        "-f",input_path
    ]

    # execute command
    println("running OCR via Ghostscript on: $input_path")
    try
        cmd = addenv(`$path_gs $flags`,"TESSDATA_PREFIX"=>path_tessdata)    # add a temporary environment variable
        run(cmd)
        println("OCR complete; saved to: $output_path")
    catch e
        error("OCR failed. (Note: Ensure Ghostscript has access to the 'tessdata' folder for language packs). Error: $e")
    end
end

# Drawio to PDF 
function drawio2pdf(input_path::String;output_path::String="",crop::Bool=true)
    if !isfile(input_path)
        error("file not found: $input_path")
    end
    if isempty(output_path)
        output_path = replace(input_path,r"\.(svg|drawio)$"i=>".pdf")
    end

    # generate Draw.io commands
    if crop == true
        cmd = `"$path_drawio" -x -f pdf --crop --transparent -o "$output_path" "$input_path"`
    else
        cmd = `"$path_drawio" -x -f pdf --transparent -o "$output_path" "$input_path"`
    end

    # convert
    println("converting: $input_path")
    try
        run(cmd)
        println("conversion complete; saved to: $output_path")
    catch e
        error("conversion failed; error: $e")
    end
end