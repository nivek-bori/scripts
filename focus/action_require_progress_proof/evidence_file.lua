local Evidence = {}
local MAX_TEXT_BYTES = 64 * 1024
local MAX_IMAGE_BYTES = 20 * 1024 * 1024
local MAX_IMAGE_EDGE = 2400

function Evidence.remove(evidence)
  if evidence and evidence.imagePath then os.remove(evidence.imagePath) end
end

function Evidence.read(path)
  local info = hs.fs.attributes(path)
  if not info or info.mode ~= "file" or info.size == 0 then
    return nil, "Choose a readable file with some content."
  end
  if info.size > MAX_IMAGE_BYTES then return nil, "Choose a file under 20 MB." end

  local file = io.open(path, "rb")
  if not file then return nil, "Couldn’t read the selected file." end
  local contents = file:read(MAX_TEXT_BYTES + 1)
  file:close()
  if not contents then return nil, "Couldn’t read the selected file." end

  local name = path:match("[^/]+$")
  if #contents <= MAX_TEXT_BYTES and utf8.len(contents) and not contents:find("[%z\1-\8\11\12\14-\31\127]") then
    if not contents:find("%S") then return nil, "Choose a text file with some content." end
    return { name = name, text = contents }
  end

  local image = hs.image.imageFromPath(path)
  if not image then return nil, "Choose a readable image or a UTF-8 text file up to 64 KB." end
  local size = image:size()
  if math.max(size.w, size.h) > MAX_IMAGE_EDGE then
    image = image:copy():size({ w = MAX_IMAGE_EDGE, h = MAX_IMAGE_EDGE }, false)
  end
  local imagePath = os.tmpname()
  if not image:saveToFile(imagePath, false, "PNG") then
    os.remove(imagePath)
    return nil, "Couldn’t prepare the image for review."
  end
  return { name = name, imagePath = imagePath }
end

return Evidence
