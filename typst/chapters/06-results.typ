= Testing and Results <sec:results>
We evaluate the system at two levels: the color model alone on recorded data, and the whole line sorting real items. 

== Offline evaluation of the color model <sec:offline>
The final dataset has 900 readings, 300 per color, collected for the final setup with `tools/log_colors.py` (@sec:nano). The median value of the clear channel is 44 for red, 54 for blue and 32 for green, with a range of 22 to 71 counts. These are small raw counts, so the sensor works close to its resolution limit, which explains why the color shares are noisy. The mean shares are $(0.52, 0.22, 0.27)$ for red, $(0.28, 0.36, 0.36)$ for green and $(0.24, 0.30, 0.45)$ for blue. Green and blue are the closest pair, so most confusion is expected between them.

@tab:cv shows grouped five-fold cross-validation, where each fold holds out whole blocks of 20 consecutive readings. The threshold rule, which compares the color shares with fixed limits, reaches 83.1% and mistakes 137 of 300 green readings for blue. The three learned models are all at or near 100%. We deployed the logistic regression because it is the simplest to export to C and to explain.
#figure(
  {
    set text(size: 8pt)
    set par(first-line-indent: 0em)
    table(
      columns: (1fr, auto, auto), align: (left, center, center), stroke: 0.4pt,
      [*Model*], [*Accuracy*], [*Std. over folds*],
      [Threshold rule (baseline)], [83.1%], [5.2 pp],
      [Logistic regression (deployed)], [100.0%], [0.0 pp],
      [Decision tree, depth 4], [100.0%], [0.0 pp],
      [MLP, 8 hidden units], [99.9%], [0.2 pp],
    )
  },
  caption: [Offline grouped cross-validation on 900 readings (scikit-learn 1.9.1).],
) <tab:cv>

This result must be read with care. All readings were recorded in one session under the same light, so a perfect score only shows that the colors are separable _under those conditions_. It says nothing about changes in lighting, which is the main weakness of this sensor, and we therefore test it online.

== Online evaluation on the line <sec:online>
*Method:* Items of one color were placed on the belt one at a time, and the line ran its normal cycle (@sec:sequencing). `tools/log_items.py` recorded, for every item, the true color, the readings that the gateway used, the chosen bin and the time at which the arm confirmed. The decision of the gateway is the final output of the system, so the numbers below include the vote and the reject rule, not only the model. The gateway decided after three readings (`MIN_SAMPLES`) or after its 2 s timeout.

The data come from three runs (`run2.csv`, `run_blue.csv` and `run1.csv`). In `run2.csv` the lighting was accidentally disturbed during the 31 blue items (see @sec:lighting), so the blue items were repeated in a separate run under the normal lighting (`run_blue.csv`). 
#figure(
  {
    set text(size: 8pt)
    set par(first-line-indent: 0em)
    table(
      columns: (auto, auto, auto, auto, auto, auto), align: (left, center, center, center, center, center), stroke: 0.4pt,
      [*True color*], [*Items*], [*Correct bin*], [*Reject bin*], [*Wrong bin*], [*Accuracy*],
      [red], [31], [30], [1], [0], [96.8%],
      [green], [31], [30], [1], [0], [96.8%],
      [blue], [19], [19], [0], [0], [100%],
      [*Total*], [*81*], [*79*], [*2*], [*0*], [*97.5%*],
    )
  },
  caption: [Online sorting (`run2.csv` for red and green, `run_blue.csv` for blue).],
) <tab:online>

*Accuracy:* 79 of 81 items went to the correct bin (97.5%; 95% Wilson interval 91.4% to 99.3%), 2 were rejected and none was sent to a wrong color bin. The first run sorted 33 of 33 items correctly (11 per color). Since the sample is small, the interval is wide, and the figure should be read as "above 90%" and not as a precise rate. The reject rate in the standard condition is 2.5%.

*Timing:* The time from the detection of the item until the arm confirms its position has a median of 0.35 s, a 95th percentile of 2.0 s and a maximum of 2.3 s. The typical reading phase is short (median 0.14 s) because the Nano publishes continuously, so the three readings are available almost immediately. The long cases are those where fewer than three usable readings arrive and the gateway waits for its 2 s timeout. After the arm confirms, the belt runs for `TRAVEL_DELAY_MS` (2 s) before the line accepts a new item, so a complete cycle takes about 2.4 s for a typical item, which we estimate and did not measure directly. In practice the rate was about five items per minute, limited by how fast items were placed on the belt by hand and not by the line.

== Effect of lighting <sec:lighting>
During the blue block of `run2.csv` (31 items), the lighting around the sensor was changed by accident, and the result is a useful stress test. Only 15 of 31 items (48%) were sorted correctly, 9 were rejected and 7 were sent to the green bin, a wrong bin. The mean confidence of the decisions dropped from 0.97 (standard lighting) to 0.83. The readings show the mechanism: in the misrouted items, blue objects produced readings classified as green with a confidence of 0.95 or higher, so the readings agreed on the wrong color and the vote could not detect it. In the rejected items the readings disagreed (for example `green:0.62 blue:0.98 green:0.62`) or had low confidence, and the confidence rule sent them to the reject bin, which is the safe outcome. After restoring the lighting, the same objects were sorted correctly in 19 of 19 cases.

Two conclusions follow. First, the system is sensitive to the light conditions, as expected from a sensor that does not control its own illumination, and the reject rule catches about 56% of the errors caused by this (9 of 16) but not all of them. Second, a vote over readings taken at the same moment cannot correct a bias that affects all the readings in the same way; a light source built into the sensor mount, or a reference reading of the empty belt to normalise the values, would address the cause and not the symptom (@sec:conclusions). We did not run a systematic test with several controlled light levels, so this analysis rests on one uncontrolled case.

== Failure analysis and limits <sec:failures>
Of the 81 standard items, two were rejected, for two different reasons. A red item had readings `red:0.62 red:0.67 green:0.64`, so the winning confidence (0.43) was below the 0.6 threshold: the model was unsure and the vote exposed it. A green item produced no usable reading at all and timed out after 2 s; a likely reason, which we did not verify, is that its clear value was below the minimum that the firmware requires (`MIN_CLEAR`), so the sketch dropped every reading.

The results have clear limits: three saturated colors, few items (81 standard items plus 33 in the earlier run), one operator in one place, items placed one at a time, and no test at the maximum belt speed.