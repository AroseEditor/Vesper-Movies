#include "AssPack.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  ASS_Image* img;
  int ox, oy;
  int tw, th;
  int page;
  int sx, sy;
} PackTile;

typedef struct {
  int th;
  int idx;
} TileSortKey;

static int compareTileKeysByHeightDesc(const void* a, const void* b) {
  return ((const TileSortKey*)b)->th - ((const TileSortKey*)a)->th;
}

static void emitQuad(
    float* vx, float x0, float y0, float x1, float y1, float u0, float v0, float u1, float v1, float r, float g,
    float b, float a) {
  const float pos[6][2] = {{x0, y0}, {x1, y0}, {x0, y1}, {x1, y0}, {x1, y1}, {x0, y1}};
  const float uv[6][2] = {{u0, v0}, {u1, v0}, {u0, v1}, {u1, v0}, {u1, v1}, {u0, v1}};
  for (int i = 0; i < 6; i++) {
    *vx++ = pos[i][0];
    *vx++ = pos[i][1];
    *vx++ = uv[i][0];
    *vx++ = uv[i][1];
    *vx++ = r;
    *vx++ = g;
    *vx++ = b;
    *vx++ = a;
  }
}

static void compositeFrame(
    ASS_Image* image, uint8_t* atlasPixels, size_t atlasCap, size_t pageBytes, float* vertices, size_t vertexCap,
    AssPackResult* out) {
  int ux0 = INT_MAX, uy0 = INT_MAX, ux1 = INT_MIN, uy1 = INT_MIN;
  for (ASS_Image* img = image; img != NULL; img = img->next) {
    if (img->w <= 0 || img->h <= 0) continue;
    if (img->dst_x < ux0) ux0 = img->dst_x;
    if (img->dst_y < uy0) uy0 = img->dst_y;
    if (img->dst_x + img->w > ux1) ux1 = img->dst_x + img->w;
    if (img->dst_y + img->h > uy1) uy1 = img->dst_y + img->h;
  }
  const int uw = ux1 - ux0;
  const int uh = uy1 - uy0;
  const size_t rgbaBytes = (size_t)uw * uh * 4;

  out->mode = ASS_PACK_MODE_COMPOSITE;
  out->requiredPages = (int)((rgbaBytes + pageBytes - 1) / pageBytes);
  out->pageCount = 1;
  if (rgbaBytes > atlasCap || vertexCap < 192) {
    out->truncated = out->totalTiles;
    return;
  }

  memset(atlasPixels, 0, rgbaBytes);
  for (ASS_Image* img = image; img != NULL; img = img->next) {
    if (img->w <= 0 || img->h <= 0) continue;
    const unsigned int c = img->color;
    const unsigned cr = (c >> 24) & 0xFFu;
    const unsigned cg = (c >> 16) & 0xFFu;
    const unsigned cb = (c >> 8) & 0xFFu;
    const unsigned ca = 0xFFu - (c & 0xFFu);
    if (ca == 0) continue;
    for (int y = 0; y < img->h; y++) {
      const uint8_t* src = img->bitmap + (size_t)y * img->stride;
      uint8_t* dst = atlasPixels + (((size_t)(img->dst_y - uy0 + y) * uw) + (size_t)(img->dst_x - ux0)) * 4;
      for (int x = 0; x < img->w; x++, dst += 4) {
        const unsigned a = (src[x] * ca + 127u) / 255u;
        if (a == 0) continue;
        const unsigned inv = 255u - a;
        dst[0] = (uint8_t)((cr * a + dst[0] * inv + 127u) / 255u);
        dst[1] = (uint8_t)((cg * a + dst[1] * inv + 127u) / 255u);
        dst[2] = (uint8_t)((cb * a + dst[2] * inv + 127u) / 255u);
        dst[3] = (uint8_t)((255u * a + dst[3] * inv + 127u) / 255u);
      }
    }
  }

  out->atlasWidth = uw;
  out->pageHeights[0] = uh;
  out->pageQuads[0] = 1;
  out->quadCount = 1;
  out->truncated = 0;
  emitQuad(
      vertices, (float)ux0, (float)uy0, (float)(ux0 + uw), (float)(uy0 + uh), 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f,
      1.0f);
}

int ass_pack_frame(
    ASS_Image* image, uint8_t* atlasPixels, size_t atlasCap, int atlasMaxW, int atlasMaxH, float* vertices,
    size_t vertexCap, AssPackResult* out) {
  memset(out, 0, sizeof(*out));
  out->mode = ASS_PACK_MODE_ATLAS;
  out->requiredPages = 1;
  out->pageCount = 1;

  const int maxQuads = (int)(vertexCap / 192);
  const size_t pageBytes = (size_t)atlasMaxW * atlasMaxH;
  int providedPages = (int)(atlasCap / pageBytes);
  if (providedPages > ASS_PACK_MAX_PAGES) providedPages = ASS_PACK_MAX_PAGES;

  int total = 0;
  for (ASS_Image* img = image; img != NULL; img = img->next) {
    if (img->w > 0 && img->h > 0) {
      int cols = (img->w + atlasMaxW - 1) / atlasMaxW;
      int rows = (img->h + atlasMaxH - 1) / atlasMaxH;
      total += cols * rows;
    }
  }
  out->totalTiles = total;
  if (total == 0) return 1;

  PackTile* tiles = (PackTile*)malloc(sizeof(PackTile) * (size_t)total);
  TileSortKey* keys = (TileSortKey*)malloc(sizeof(TileSortKey) * (size_t)total);
  if (!tiles || !keys) {
    free(tiles);
    free(keys);
    return 0;
  }
  int n = 0;
  for (ASS_Image* img = image; img != NULL; img = img->next) {
    if (img->w <= 0 || img->h <= 0) continue;
    out->srcPixels += (long long)img->w * img->h;
    for (int oy = 0; oy < img->h; oy += atlasMaxH) {
      int th = img->h - oy;
      if (th > atlasMaxH) th = atlasMaxH;
      for (int ox = 0; ox < img->w; ox += atlasMaxW) {
        int tw = img->w - ox;
        if (tw > atlasMaxW) tw = atlasMaxW;
        tiles[n] = (PackTile){.img = img, .ox = ox, .oy = oy, .tw = tw, .th = th, .page = -1, .sx = -1, .sy = -1};
        keys[n] = (TileSortKey){.th = th, .idx = n};
        n++;
      }
    }
  }
  int truncated = 0;

  qsort(keys, (size_t)n, sizeof(TileSortKey), compareTileKeysByHeightDesc);
  int cursorX = 0, cursorY = 0, rowH = 0, packedH = 0, accepted = 0;
  for (int i = 0; i < n; i++) {
    PackTile* t = &tiles[keys[i].idx];
    if (accepted >= maxQuads) break;
    int cx = cursorX, cy = cursorY, rh = rowH;
    if (cx + t->tw > atlasMaxW) {
      cy += rh;
      cx = 0;
      rh = 0;
    }
    if (cy + t->th > atlasMaxH) continue;
    t->page = 0;
    t->sx = cx;
    t->sy = cy;
    cursorX = cx + t->tw;
    cursorY = cy;
    rowH = (t->th > rh) ? t->th : rh;
    if (cy + t->th > packedH) packedH = cy + t->th;
    accepted++;
  }

  if (accepted == n) {
    out->pageHeights[0] = packedH;
    out->pageQuads[0] = accepted;
  } else {
    for (int i = 0; i < n; i++) {
      tiles[i].page = -1;
      tiles[i].sx = -1;
      tiles[i].sy = -1;
    }
    int requiredPages = 1;
    int page = 0, cx = 0, cy = 0, rh = 0, placed = 0;
    for (int i = 0; i < n; i++) {
      PackTile* t = &tiles[i];
      if (cx + t->tw > atlasMaxW) {
        cy += rh;
        cx = 0;
        rh = 0;
      }
      if (cy + t->th > atlasMaxH) {
        page++;
        cx = 0;
        cy = 0;
        rh = 0;
      }
      if (page + 1 > requiredPages) requiredPages = page + 1;
      if (page < providedPages && placed < maxQuads) {
        t->page = page;
        t->sx = cx;
        t->sy = cy;
        if (cy + t->th > out->pageHeights[page]) out->pageHeights[page] = cy + t->th;
        out->pageQuads[page]++;
        placed++;
      }
      cx += t->tw;
      rh = (t->th > rh) ? t->th : rh;
    }
    if (requiredPages > ASS_PACK_MAX_PAGES || n > maxQuads) {
      free(tiles);
      free(keys);
      memset(out->pageHeights, 0, sizeof(out->pageHeights));
      memset(out->pageQuads, 0, sizeof(out->pageQuads));
      compositeFrame(image, atlasPixels, atlasCap, pageBytes, vertices, vertexCap, out);
      return 1;
    }
    out->requiredPages = requiredPages;
    out->pageCount = (requiredPages < providedPages) ? requiredPages : providedPages;
    accepted = placed;
    truncated = n - placed;
  }

  out->truncated = truncated;
  if (accepted == 0) {
    free(tiles);
    free(keys);
    memset(out->pageHeights, 0, sizeof(out->pageHeights));
    memset(out->pageQuads, 0, sizeof(out->pageQuads));
    return 1;
  }

  for (int p = 0; p < out->pageCount; p++) {
    memset(atlasPixels + (size_t)p * pageBytes, 0, (size_t)atlasMaxW * out->pageHeights[p]);
  }

  int qi = 0;
  for (int i = 0; i < n; i++) {
    PackTile* t = &tiles[i];
    if (t->page < 0) continue;
    ASS_Image* img = t->img;
    const int px = t->sx;
    const int py = t->sy;
    uint8_t* pageBase = atlasPixels + (size_t)t->page * pageBytes;

    for (int y = 0; y < t->th; y++) {
      uint8_t* dst = pageBase + (size_t)(py + y) * atlasMaxW + px;
      const uint8_t* src = img->bitmap + (size_t)(t->oy + y) * img->stride + t->ox;
      memcpy(dst, src, (size_t)t->tw);
    }

    const unsigned int c = img->color;
    emitQuad(
        vertices + (size_t)qi * 48, (float)(img->dst_x + t->ox), (float)(img->dst_y + t->oy),
        (float)(img->dst_x + t->ox + t->tw), (float)(img->dst_y + t->oy + t->th), (float)px / (float)atlasMaxW,
        (float)py / (float)atlasMaxH, (float)(px + t->tw) / (float)atlasMaxW, (float)(py + t->th) / (float)atlasMaxH,
        (float)((c >> 24) & 0xFFu) / 255.0f, (float)((c >> 16) & 0xFFu) / 255.0f, (float)((c >> 8) & 0xFFu) / 255.0f,
        (float)(0xFFu - (c & 0xFFu)) / 255.0f);
    qi++;
  }

  free(tiles);
  free(keys);
  out->quadCount = qi;
  out->atlasWidth = atlasMaxW;
  return 1;
}
