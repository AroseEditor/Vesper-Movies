#pragma once

namespace vyse {

class ScreensaverInhibitor {
 public:
  void Acquire(const char* reason);
  void Release();

 private:
  unsigned int cookie_ = 0;
  int mode_ = 0;
};

}
