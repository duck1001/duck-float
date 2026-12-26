#import "GraceSplit.h"

// Private, main queue only. Public preferences/reload live in GSFloatFeatures.h.
void GSScheduleRaised(_G573996df *item);
void GSSchedulePlaceMain(_G573996df *item);
void GSScheduleShelve(_G573996df *item);
void GSScheduleLayout(_G554d6b94 *panel);
CGPoint GSScheduleAnchor(_G573996df *item, double *size);
void GSScheduleInsets(GSWindowLayout host, CGFloat *left, CGFloat *right);
CGFloat GSScheduleTopInset(GSWindowLayout host);
void GSScheduleSwitchSide(void);
