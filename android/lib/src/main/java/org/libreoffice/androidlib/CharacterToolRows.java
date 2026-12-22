package org.libreoffice.androidlib;

import android.view.View;
import android.widget.LinearLayout;

/** Keep both groups on one line only when every button retains its touch width. */
final class CharacterToolRows {
    private CharacterToolRows() {}

    static void adapt(LinearLayout parent, View first, View second, int cell, int gap, int rowGap) {
        LinearLayout.LayoutParams tail = (LinearLayout.LayoutParams) second.getLayoutParams();
        tail.topMargin = rowGap;
        parent.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            int count = ((LinearLayout) first).getChildCount() + ((LinearLayout) second).getChildCount();
            boolean fits = r - l - v.getPaddingLeft() - v.getPaddingRight() >= count * (cell + gap) - gap;
            int orientation = fits ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL;
            if (parent.getOrientation() == orientation) return;
            parent.setOrientation(orientation);
            LinearLayout.LayoutParams head = (LinearLayout.LayoutParams) first.getLayoutParams();
            head.width = fits ? 0 : LinearLayout.LayoutParams.MATCH_PARENT;
            head.weight = fits ? 1f : 0f;
            first.setLayoutParams(head);
            tail.width = fits ? 0 : LinearLayout.LayoutParams.WRAP_CONTENT;
            tail.weight = fits ? (float) ((LinearLayout) second).getChildCount()
                    / ((LinearLayout) first).getChildCount() : 0f;
            tail.topMargin = fits ? 0 : rowGap;
            tail.setMarginStart(fits ? gap : 0);
            second.setLayoutParams(tail);
            for (View group : new View[]{first, second}) {
                LinearLayout row = (LinearLayout) group;
                for (int i = 0; i < row.getChildCount(); i++) {
                    View button = row.getChildAt(i);
                    LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) button.getLayoutParams();
                    boolean stretch = fits || group == first;
                    lp.width = stretch ? 0 : cell;
                    lp.weight = stretch ? 1f : 0f;
                    button.setLayoutParams(lp);
                }
            }
        });
    }
}
