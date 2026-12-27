module helloworld.app;

import helloworld.controller : HelloController;
import helloworld.model : HelloModel;
import helloworld.view : HelloView;
import yguilib.app : App;

void main() {
  auto app = App.makeAppWithTitleWh("yguilib Hello World", 640, 480);

  auto handle = app.getUi().getModelStore().createShared!HelloModel();
  auto view = new HelloView(app.getUi(), handle.reader());
  app.withRootWidget(view.rootWidget());

  auto controller = new HelloController(app.getUi(), handle, view);
  app.getUi().pushController(controller);
  app.run();
}
