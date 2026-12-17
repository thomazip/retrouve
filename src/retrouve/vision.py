"""Apple Vision: tags de cena e contagem de rostos, tudo local."""
import Vision
from Foundation import NSURL
from .config import TAG_MIN_CONFIDENCE

def analyze(image_path: str) -> tuple[list[tuple[str, float]], int]:
    url = NSURL.fileURLWithPath_(image_path)
    handler = Vision.VNImageRequestHandler.alloc().initWithURL_options_(url, None)
    classify = Vision.VNClassifyImageRequest.alloc().init()
    faces = Vision.VNDetectFaceRectanglesRequest.alloc().init()
    ok, err = handler.performRequests_error_([classify, faces], None)
    if not ok:
        return [], 0
    tags = [(str(o.identifier()), float(o.confidence()))
            for o in (classify.results() or []) if o.confidence() >= TAG_MIN_CONFIDENCE]
    return tags, len(faces.results() or [])
