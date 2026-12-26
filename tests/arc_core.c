/* cc -std=c11 -Wall -Wextra -Werror tests/arc_core.c -lm -o /tmp/arc-core && /tmp/arc-core */
#include "../gracesplit/GSArcInteraction.h"
#include <assert.h>
#include <stdio.h>

static GSArcGeometry geometry(int right, int rect) {
    return GSArcMakeGeometry(390,844,0,0,47,34,9,36,1,2,1,right,rect,6,28,0);
}
static void layoutCases(void) {
    int cases = 0;
    for (int side = 0; side <= 1; side++) for (int rect = 0; rect <= 1; rect++) {
        GSArcGeometry g = geometry(side,rect);
        double x = side ? 390 : 0, sign = side ? -1 : 1;
        assert(GSArcContainsTrigger(g,x,844));
        assert(GSArcContainsTrigger(g,x+36*sign,844));
        assert(!GSArcContainsTrigger(g,x,807));
        assert(!GSArcContainsTrigger(g,x-sign,844));
        assert(!GSArcContainsTrigger(g,x,845));
        assert(!GSArcContainsTrigger(g,x+36*sign,808));
        assert(GSArcContainsTrigger(g,x+30*sign,814) == rect);
        assert(!GSArcContainsTrigger(g,NAN,844));
        assert(g.originY == 801 && g.originX == x+9*sign);
        assert(GSArcFraction(g,g.originX+100*sign,g.originY,1) == 0);
        assert(GSArcFraction(g,g.originX,g.originY-100,0) == 1);
        assert(fabs(GSArcFraction(g,g.originX+50*sign,g.originY-50,0)-.5) < 1e-6);
        assert(GSArcFraction(g,g.originX,g.originY,.3) == .3);
        GSArcLayout l;
        int counts[7] = {1,0,2};
        GSArcBuildLayout(&l,g,counts);
        assert(l.diameter == 36 && l.radii[0] == 104);
        GSArcPoint gap = GSArcPolar(g,l.radii[2],GS_ARC_HALF_PI/2);
        assert(GSArcHitTest(&l,gap.x,gap.y).ring == -1);
        assert(GSArcHitTest(&l,NAN,0).ring == -1);
        assert(GSArcHitTest(&l,g.originX,g.originY).ring == -1);
    }
    for (int side=0; side<2; side++) for (int land=0; land<2; land++)
    for (int a=0; a<=4; a++) for (int t=0; t<=3; t++)
    for (int row=4; row<=7; row++) for (int size=20; size<=40; size+=10)
    for (int gap=0; gap<=12; gap+=6) {
        double inset=land?44:0, top=land?0:40;
        GSArcGeometry g=GSArcMakeGeometry(land?667:320,land?320:667,inset,inset,top,34,40,36,1,a,t,side,0,row,size,gap);
        int counts[7]={0}; GSArcLayout l;
        for (int i=0;i<g.ringCount;i++) counts[i]=GSArcRingCapacity(g,i);
        GSArcBuildLayout(&l,g,counts);
        assert(l.outerRadius<=g.available+1e-6);
        for (int i=0;i<g.ringCount;i++) {
            assert(counts[i]==row+i*2);
            for (int j=0;j<counts[i];j++) {
                GSArcPoint p=l.centers[i][j];
                double r=l.diameter*.5-1e-6;
                assert(p.x-r>=inset && p.x+r<=g.width-inset && p.y-r>=top && p.y+r<=g.height-34);
                GSArcHit h=GSArcHitTest(&l,p.x,p.y);
                assert(h.ring==i && h.slot==j);
                if (i) assert(l.radii[i]-l.radii[i-1]>=2*r);
                if (j) { GSArcPoint q=l.centers[i][j-1]; assert(hypot(q.x-p.x,q.y-p.y)>=2*r); }
            }
        }
        cases++;
    }
    printf("Arc: %d layout combinations passed\n",cases);
}
static void interactions(void) {
    GSArcInteraction s={0}; GSArcGeometry g=geometry(0,0);
    GSArcPoint corner={0,844}, p={90,720}, q={98,720};
    GSArcHit a={0,0}, b={1,3}, miss={-1,-1};
    assert(!GSArcBegin(&s,g,p));
    assert(GSArcBegin(&s,g,corner));
    assert(!GSArcFinish(&s));
    assert(GSArcBegin(&s,g,corner));
    assert(GSArcMove(&s,g,(GSArcPoint){12,828})==GSArcArmed);
    assert(GSArcMove(&s,g,p)==GSArcTracking);
    assert(GSArcSelect(&s,a,GSArcAdjustTool,0));
    unsigned long stale=s.hover;
    assert(!GSArcSelect(&s,a,GSArcAdjustTool,.5));
    assert(!GSArcFireHold(&s,s.hover,.999,p));
    assert(GSArcSelect(&s,miss,GSArcNoHold,1));
    assert(GSArcSelect(&s,a,GSArcAdjustTool,2));
    assert(!GSArcFireHold(&s,stale,4,p));
    assert(GSArcFireHold(&s,s.hover,4,p)==GSArcAdjustTool);
    assert(GSArcMove(&s,g,p)==GSArcAdjusting && s.requireMove);
    assert(GSArcMove(&s,g,q)==GSArcAdjusting && !s.requireMove);
    assert(!GSArcSelect(&s,b,GSArcNoHold,5) && !GSArcFinish(&s));
    for (int i=0;i<2;i++) {
        assert(GSArcBegin(&s,g,corner)); assert(GSArcMove(&s,g,p)==GSArcTracking);
        assert(GSArcSelect(&s,b,GSArcFlipPage,0));
        assert(GSArcFireHold(&s,s.hover,.7,p)==GSArcFlipPage);
        assert(!GSArcSelect(&s,a,GSArcNoHold,2));
        unsigned long generation=s.generation;
        if (i) { GSArcMove(&s,g,q); assert(GSArcSelect(&s,a,GSArcNoHold,3)); }
        assert(GSArcFinish(&s)==i && generation!=s.generation);
    }
    assert(GSArcBegin(&s,g,corner)); assert(GSArcMove(&s,g,p)==GSArcTracking);
    assert(GSArcSelect(&s,b,GSArcFlipPage,5)); stale=s.hover;
    GSArcCancel(&s); assert(!GSArcFireHold(&s,stale,9,p)); assert(!GSArcFinish(&s));
    puts("Arc: tap / 20pt / hover / cancellation / page re-arm / adjust / commit passed");
}
static void pagination(void) {
    for (int tools=0;tools<=1;tools++) for (int row=4;row<=7;row++) {
        GSArcGeometry g=geometry(1,0); g.firstRow=row;
        size_t total=tools?15:113,start=0;
        GSArcPage first=GSArcSlice(g,tools,total,0);
        for (size_t i=0;i<first.pages;i++) {
            GSArcPage s=GSArcSlice(g,tools,total,i);
            assert(s.start==start && s.count>0);
            assert(s.count+2<=(size_t)(tools?row:2*row+6)); start+=s.count;
        }
        assert(start==total && GSArcSlice(g,tools,total,first.pages).start==0);
        assert(GSArcSlice(g,tools,0,0).count==0);
    }
    puts("Arc: app/tool pagination and wrap passed");
}
int main(void) { layoutCases(); pagination(); interactions(); return 0; }
