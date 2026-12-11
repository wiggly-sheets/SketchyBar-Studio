#ifndef SKETCHYBAR_PREVIEW_TEST_H
#define SKETCHYBAR_PREVIEW_TEST_H

#include "sketchybar_preview.h"

/* The test-only accessors of the preview core. They are not part of the
   preview API and the app never calls them. They exist so that the tests
   of the preview core can read the state of the vendored model without
   reaching into it. They build in the CSketchyBarTestSupport target, so
   no test symbol ships in the app. */

/* The fixed width of an item, or -1 when the item has none or is unknown. */
SB_API int sb_preview_test_item_width(sb_preview_t* preview, const char* alias);

/* The left padding of the background of an item, or -1 when the item is
   unknown. */
SB_API int sb_preview_test_item_padding_left(sb_preview_t* preview, const char* alias);

/* The serialized form of an item, the same text `sketchybar --query <item>`
   answers with. The caller owns the string and releases it with free().
   It is NULL when no item has that alias.

   The text is NOT always valid JSON: the vendored code writes the text of
   a label without escaping it (src/text.c:1027), so a label that holds a
   quote or a newline breaks a JSON parser. The daemon has the same
   defect. */
SB_API char* sb_preview_test_item_serialize(sb_preview_t* preview, const char* alias);

/* The bitmap of an item, in the scale of the backing bitmap. The caller
   owns the image and releases it with sb_preview_release_image. It is NULL
   when no item has that alias, or when the item has no window yet. */
SB_API CGImageRef sb_preview_test_item_image(sb_preview_t* preview, const char* alias);

/* The environment the child of the script runner receives, one "KEY=VALUE"
   per line. The caller owns the string and releases it with free(). */
SB_API char* sb_preview_test_child_environment(void);

#endif
