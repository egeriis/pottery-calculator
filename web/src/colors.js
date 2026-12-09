// Each layer's colour, by position. The first is the clay colour the app always used.
// The iPhone app uses the same colours (LayerColors in EditorView.swift).
export const LAYER_COLORS = ['var(--clay-base)', '#3e8e7e', '#7b68c4', '#c9932e', '#b04f7a', '#4f7fbf', '#6c9a3f', '#8a6f5a'];
export const layerColor = i => LAYER_COLORS[i % LAYER_COLORS.length];
