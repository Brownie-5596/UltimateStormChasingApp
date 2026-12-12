# Your road corrections

Corrections you make in the app (Map › tap a road › **Fix this road**) are exported from
**Settings › Chase modules › Roads › Export my corrections** as a `.geojson` file. Put that file in this folder
(any name ending in `.geojson`) and the next roads build folds them into the data: the road takes your surface
("Your correction", high confidence), or gets an "impassable when wet" / "closed" mark that the driving alerts use.
