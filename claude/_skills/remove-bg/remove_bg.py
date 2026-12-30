"""Remove image backgrounds or trim empty margins; never overwrites a file."""

import argparse
import sys
from pathlib import Path

from PIL import Image

MARGIN = 8
# alpha at or below this is invisible noise that would defeat the trim
FAINT = 8


def has_transparency(image):
    if not image.has_transparency_data:
        return False
    return image.convert("RGBA").getchannel("A").getextrema()[0] < 255


def trim(image):
    box = image.getchannel("A").point(lambda a: 255 if a > FAINT else 0).getbbox()
    if box is None:
        raise ValueError("the result is fully transparent")
    left, top, right, bottom = box
    return image.crop((
        max(left - MARGIN, 0),
        max(top - MARGIN, 0),
        min(right + MARGIN, image.width),
        min(bottom + MARGIN, image.height),
    ))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--model", default="isnet-anime",
                        choices=["isnet-anime", "birefnet-general"])
    parser.add_argument("--trim", action="store_true", help="crop empty margins")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--trim-only", action="store_true",
                      help="keep the existing transparency, only crop margins")
    mode.add_argument("--force", action="store_true",
                      help="remove the background even if already transparent")
    args = parser.parse_args()

    suffix = "-trimmed" if args.trim_only else "-transparent"
    outputs = [f.with_name(f"{f.stem}{suffix}.png") for f in args.files]
    taken = [str(o) for o in outputs if o.exists()]
    if taken or len(set(outputs)) != len(outputs):
        sys.exit(f"output exists or two inputs share a name: {', '.join(taken)}")

    if not args.trim_only and not args.force:
        transparent = [str(f) for f in args.files
                       if has_transparency(Image.open(f))]
        if transparent:
            print(f"ALREADY TRANSPARENT: {', '.join(transparent)}")
            sys.exit(3)

    session = None
    if not args.trim_only:
        from rembg import new_session, remove

        session = new_session(args.model)

    for source, output in zip(args.files, outputs):
        image = Image.open(source)
        if args.trim_only:
            result = image.convert("RGBA")
        else:
            result = remove(image, session=session).convert("RGBA")
        if args.trim or args.trim_only:
            result = trim(result)
        alpha = result.getchannel("A")
        if alpha.getextrema()[1] == 0:
            sys.exit(f"{source}: the result is fully transparent, not saved")
        clear = alpha.histogram()[0] / (result.width * result.height)
        result.save(output)
        print(f"{output}: {result.width}x{result.height}, {clear:.1%} transparent")


if __name__ == "__main__":
    main()
