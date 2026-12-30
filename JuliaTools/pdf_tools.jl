# need MuPDF and Ghostscript installed
# make sure the path names of PDFs have ".pdf" at the end

using Pkg;Pkg.activate(raw"D:\Toolboxes\JuliaTools");  # change to the path of the folder PDFTools.jl is in

const PATH_MU = raw"D:\Program Files\mupdf-1.28.0-windows\mutool.exe"  # change to local MuPDF mutool path
const PATH_GS = raw"D:\Program Files\gs\gs10.06.0\bin\gswin64c.exe" # change to the local Ghostscript installation path
const PATH_TESSDATA = raw"D:\Program Files\gs\gs10.06.0\Resource\tessdata"  # change to Tess data path for Ghostscript OCR

# repair and compress PDF
"""
    repair_pdf(input_path;method="MuPDF",output_path=nothing)
- can choose between `method="MuPDF"` for general repair and `method="Ghostscript"` for a complete rebuild
"""
function repair_pdf(input_path::AbstractString;method::AbstractString="MuPDF",output_path::Union{AbstractString,Nothing}=nothing)
    isfile(input_path) || error("input file not found: $input_path")
    if isnothing(output_path)
        output_path = replace(input_path,".pdf"=>"_fixed.pdf")
    end

    if method == "MuPDF"
        cmd = `"$PATH_MU" clean -g "$input_path" "$output_path"`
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
        cmd = `$PATH_GS $flags`
    else
        error("method does not exist: $method")
    end

    # execute command
    println("processing: $input_path")
    run(cmd)
    println("repair complete; saved to: $output_path")
end

# merge PDFs
"""
    merge_pdfs(input_files::AbstractVector{String};output_path=nothing)
"""
function merge_pdfs(input_files::AbstractVector{String};output_path::Union{AbstractString,Nothing}=nothing)
    isempty(input_files) && error("input vector is empty; provide at least one PDF")
    all(isfile,input_files) || error("input file(s) not found: $(filter(!isfile,input_files))")
    if isnothing(output_path)
        output_path = replace(input_files[1],".pdf"=>"_merged.pdf")
    end

    # MuPDF syntax: mutool merge -o output.pdf input1.pdf input2.pdf
    cmd = vcat(["merge","-o",output_path],input_files)
    println("merging $(length(input_files)) files")
    run(`"$PATH_MU" $cmd`)
    println("merge complete; saved to: $output_path")
end

# extract pages
"""
    extract_pages(input_path,page_list;output_path=nothing)
"""
function extract_pages(input_path::AbstractString,page_list::AbstractVector{Int64};output_path::Union{AbstractString,Nothing}=nothing)
    isfile(input_path) || error("input file not found: $input_path")
    if isnothing(output_path)
        output_path = replace(input_path,".pdf"=>"_extracted.pdf")
    end

    # convert Vector to String
    page_list_string = join(page_list,",")

    # MuPDF syntax for extraction: mutool clean input.pdf output.pdf [pages]
    cmd = `"$PATH_MU" clean "$input_path" "$output_path" $page_list_string`
    println("extracting pages $page_list_string")
    run(cmd)
    println("extraction complete; saved to: $output_path")
end

# OCR 
"""
    ocr(input_path;language="eng",dpi=300,output_path=nothing)
"""
function ocr(input_path::AbstractString;language::AbstractString="eng",dpi=300,output_path::Union{AbstractString,Nothing}=nothing)
    isfile(input_path) || error("input file not found: $input_path")
    if isnothing(output_path)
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
        cmd = addenv(`$PATH_GS $flags`,"TESSDATA_PREFIX"=>PATH_TESSDATA)    # add a temporary environment variable
        run(cmd)
        println("OCR complete; saved to: $output_path")
    catch e
        error("OCR failed. (Note: Ensure Ghostscript has access to the 'tessdata' folder for language packs). Error: $e")
    end
end