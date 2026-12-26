#include "../gracesplit/GSGeometryCore.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    const double devices[][2] = {{375,667},{390,844},{430,932},{768,1024}};
    int checks = 0;
    for (int device=0; device<4; ++device) for(int orientation=0;orientation<2;++orientation) {
        double w=devices[device][orientation], h=devices[device][1-orientation];
        for(unsigned corner=0;corner<4;++corner) {
            double sx=corner&1 ? -1 : 1, sy=corner&2 ? -1 : 1;
            for (int i=-40; i<=40; ++i) {
                double d=i/100.0;
                double actual=GSDuckZoom(.55,w,h,sx*d*w/2,sy*d*h/2,corner);
                double expected=fmin(.7,fmax(.25,.55+d));
                assert(fabs(actual-expected)<1e-10);
                checks++;
            }
        }
        double half=h*.275;
        double travel=h/2-half-12;
        assert(GSDuckAtBottom(h,half,h/2,0,travel+1));
        assert(!GSDuckAtBottom(h,half,h/2,0,travel-1));
        assert(!GSDuckAtBottom(h,half,h/2,travel+10,travel+1));
        assert(!GSDuckAtBottom(h,half,h-half-12,0,12));
        assert(!GSDuckAtBottom(h,half,h-half-12,0,-60));
        checks+=5;
    }
    printf("PASS %d center zoom and edge activation cases\n",checks);
}
