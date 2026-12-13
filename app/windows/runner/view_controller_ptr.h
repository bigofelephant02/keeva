#ifndef RUNNER_VIEW_CONTROLLER_PTR_H_
#define RUNNER_VIEW_CONTROLLER_PTR_H_

#include <flutter_windows.h>

#include <memory>

namespace keelune::win {

struct ViewControllerDeleter {
  void operator()(FlutterDesktopViewControllerRef controller) const noexcept {
    if (controller != nullptr) {
      FlutterDesktopViewControllerDestroy(controller);
    }
  }
};

using ViewControllerPtr =
    std::unique_ptr<FlutterDesktopViewController, ViewControllerDeleter>;

}  // namespace keelune::win

#endif  // RUNNER_VIEW_CONTROLLER_PTR_H_
