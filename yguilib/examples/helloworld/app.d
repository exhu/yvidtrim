module helloworld.app;

import helloworld.controller : HelloController;
import helloworld.model : HelloModel;
import helloworld.view : HelloView;
import yguilib.app : App;
import yguilib.model : ModelTracker;

void main() {
  auto app = App.makeAppWithTitleWh("yguilib Hello World", 640, 480);

  auto tracker = ModelTracker!HelloModel(new HelloModel());
  auto view = new HelloView(app.getUi(), tracker);
  app.withRootWidget(view.rootWidget());

  auto controller = new HelloController(app.getUi(), tracker, view);
  app.getUi().pushController(controller);
  view.update();
  app.run();
}
